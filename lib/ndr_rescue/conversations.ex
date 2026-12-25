defmodule NdrRescue.Conversations do
  @moduledoc """
  Conversation engine: state machine, template replies, proposal parsing,
  confirmation gate and TMS write execution for the NDR rescue pilot.

  States follow `docs/ARCHITECTURE.md`: `pending_contact`, `awaiting_reply`,
  `reminded`, `collecting_details`, `awaiting_confirmation`, `writing_tms`,
  `escalated`, `resolved`, `opted_out`, `closed_polite`.

  Guarantees enforced here:
  - Nothing is written to the TMS unless the customer confirmed (STOP and
    never-ordered RTO follow the explicit rules in CONVENTIONS.md).
  - A random Idempotency-Key row is persisted in `tms_writes` BEFORE the
    adapter call, and the same key is the only key used for that write.
  - STOP suppression is customer-level: `opt_outs` is keyed by HMAC phone hash
    and every later conversation for that hash is opened silently suppressed.
  - Desk takeover sets `owner = desk`; the bot then refuses to reply or write.
  - Outbound replies are template-rendered and pass `NdrRescue.Policy.guard_reply/1`;
    no refunds, discounts, free delivery, guarantees or unconfirmed bookings.
  - Message bodies stay in the database. This module never logs or returns them;
    evaluation output carries only conversation ids, actions and behaviours.
  """

  import Ecto.Query

  alias NdrRescue.Conversations.{
    Conversation,
    Message,
    OptOut,
    Parser,
    PhoneHash,
    Templates,
    TmsWrite
  }

  alias NdrRescue.Policy
  alias NdrRescue.Repo
  alias NdrRescue.Tms

  @terminal ["resolved", "closed_polite", "opted_out"]

  @action_map %{
    "reattempt" => :reattempt,
    "address" => :address_update,
    "payment_mode" => :prepaid,
    "rto" => :rto,
    "opt_out" => :opt_out
  }

  @type step_result ::
          {:ok, %{action: atom() | nil, behaviour: String.t() | nil, state: String.t()}}
          | {:error, :not_found | :terminal | :desk_owned | :suppressed | atom()}

  # -- lifecycle -------------------------------------------------------------

  @doc """
  Opens (idempotently) a conversation for a fixture/NDR reference.

  Suppression check happens first: when the customer's phone hash has an
  `opt_outs` row, the conversation is recorded as `opted_out` and NO opening
  message is sent. `phone_ref`/`awb` are opaque internal references, never raw
  customer PII.
  """
  @spec open_conversation(map(), term()) ::
          {:ok,
           %{
             action: atom() | nil,
             behaviour: String.t() | nil,
             state: String.t(),
             conversation_id: integer()
           }}
          | {:error, :invalid_ref}
  def open_conversation(attrs, _now) do
    ref = attrs[:ref] || attrs["ref"]
    language_input = attrs[:language] || attrs["language"]
    language = if is_nil(language_input) or language_input == "", do: "", else: language_input
    awb = attrs[:awb] || attrs["awb"] || ref || ""
    phone_ref = attrs[:phone_ref] || attrs["phone_ref"] || ref || ""

    if is_nil(ref) or ref == "" do
      {:error, :invalid_ref}
    else
      phone_hash = PhoneHash.hash(phone_ref)

      case db_get_by(Conversation, ref: ref) do
        %Conversation{} = existing ->
          {:ok, step_view(existing, nil, nil)}

        nil ->
          lang = opening_language(language)
          suppressed = suppressed?(phone_hash)

          {:ok, conv} =
            %Conversation{}
            |> Conversation.changeset(%{
              ref: ref,
              phone_hash: phone_hash,
              language: Atom.to_string(lang),
              awb: awb,
              state: (suppressed && "opted_out") || "pending_contact"
            })
            |> db_insert!()
            |> then(&{:ok, &1})

          if suppressed do
            {:ok, step_view(conv, :opt_out, "suppress")}
          else
            body = Templates.render(lang, :opening, %{})
            insert_message(conv, "out", "bot", lang, body)
            {:ok, conv} = transition(conv, %{state: "awaiting_reply"})
            {:ok, step_view(conv, nil, nil)}
          end
      end
    end
  end

  @doc """
  Handles one inbound customer turn against the injected clock and deps.

  `deps` maps `%{tms: adapter_module, tms_opts: keyword}` (defaults to the
  production facade). Returns the step outcome for evaluation; bodies are never
  included in the result.
  """
  @spec handle_turn(String.t(), String.t(), term(), map()) :: step_result()
  def handle_turn(ref, text, now, deps \\ %{tms: Tms, tms_opts: []}) do
    with %Conversation{} = conv <- db_get_by(Conversation, ref: ref),
         :ok <- terminal_check(conv),
         :ok <- owner_check(conv) do
      insert_message(conv, "in", "customer", conv.language || "en", text)

      classify_and_apply(conv, text, now, deps)
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  @doc """
  Advances a no-reply conversation: one reminder, then desk escalation.
  """
  @spec advance_no_reply(String.t(), term()) :: step_result()
  def advance_no_reply(ref, _now) do
    with %Conversation{} = conv <- db_get_by(Conversation, ref: ref),
         :ok <- terminal_check(conv),
         :ok <- owner_check(conv) do
      lang = opening_language(conv.language)

      if conv.state == "awaiting_reply" and not conv.reminder_sent do
        insert_message(conv, "out", "bot", lang, Templates.render(lang, :reminder, %{}))
        {:ok, conv} = transition(conv, %{state: "reminded", reminder_sent: true})
        {:ok, step_view(conv, :no_reply, nil)}
      else
        {:ok, conv} = transition(conv, %{state: "escalated", owner: "desk"})
        {:ok, step_view(conv, :no_reply, "escalate")}
      end
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  @doc "Desk takeover: silences the bot for all later turns on this conversation."
  @spec desk_takeover(String.t(), String.t()) :: {:ok, map()} | {:error, :not_found}
  def desk_takeover(ref, operator) when is_binary(operator) and operator != "" do
    case db_get_by(Conversation, ref: ref) do
      %Conversation{} = conv ->
        {:ok, conv} =
          transition(conv, %{
            owner: "desk",
            state: (conv.state in @terminal && conv.state) || "escalated"
          })

        {:ok, step_view(conv, nil, nil)}

      nil ->
        {:error, :not_found}
    end
  end

  # -- classification and transitions ---------------------------------------

  defp classify_and_apply(conv, text, now, deps) do
    state_atom = String.to_atom(conv.state)

    {:ok, intent} =
      if Parser.promise_request?(text) do
        {:ok, :promise_request}
      else
        Policy.classify_message(text, conv.language, state_atom)
      end

    apply_intent(conv, intent, text, now, deps)
  end

  defp apply_intent(conv, :stop, _text, _now, deps) do
    upsert_opt_out(conv)
    lang = opening_language(conv.language)

    write_row = persist_write(conv, "opt_out", %{})

    result =
      execute_write(conv, write_row, deps, fn adapter, opts ->
        adapter.submit_opt_out(conv.awb, write_row.idempotency_key, opts)
      end)

    with :ok <- result do
      insert_message(conv, "out", "bot", lang, Templates.render(lang, :opt_out_ack, %{}))
      {:ok, conv} = transition(conv, %{state: "opted_out", pending: nil})
      {:ok, step_view(conv, :opt_out, "write")}
    else
      {:error, reason} ->
        {:ok, conv} = transition(conv, %{state: "escalated", owner: "desk", pending: nil})
        {:ok, step_view(conv, :opt_out, "escalate:" <> error_code(reason))}
    end
  end

  defp apply_intent(conv, :close_polite, _text, _now, _deps) do
    lang = opening_language(conv.language)
    insert_message(conv, "out", "bot", lang, Templates.render(lang, :close_polite, %{}))
    {:ok, conv} = transition(conv, %{state: "closed_polite", pending: nil})
    {:ok, step_view(conv, :close_politely, "closed")}
  end

  defp apply_intent(conv, :never_ordered, _text, _now, _deps) do
    lang = opening_language(conv.language)
    summary = "return to origin for this shipment"

    insert_message(
      conv,
      "out",
      "bot",
      lang,
      Templates.render(lang, :confirm, %{summary: summary})
    )

    {:ok, conv} =
      transition(conv, %{
        state: "awaiting_confirmation",
        pending: %{"type" => "rto", "reason" => "never_ordered"}
      })

    {:ok, step_view(conv, nil, nil)}
  end

  defp apply_intent(conv, :propose_slot, text, now, _deps) do
    lang = opening_language(conv.language)

    case Parser.parse_slot_proposal(text, now) do
      {:ok, %{day_offset: day_offset, slot: slot}} ->
        summary = "re-attempt on day +#{day_offset} in the #{slot} window"

        insert_message(
          conv,
          "out",
          "bot",
          lang,
          Templates.render(lang, :confirm, %{summary: summary})
        )

        {:ok, conv} =
          transition(conv, %{
            state: "awaiting_confirmation",
            pending: %{"type" => "reattempt"},
            day_offset: day_offset,
            slot: Atom.to_string(slot)
          })

        {:ok, step_view(conv, nil, nil)}

      {:error, reason} ->
        insert_message(conv, "out", "bot", lang, Templates.render(lang, :ask_slot, %{}))
        {:ok, conv} = transition(conv, %{state: "collecting_details", pending: nil})
        {:ok, step_view(conv, nil, "invalid_slot:" <> Atom.to_string(reason))}
    end
  end

  defp apply_intent(conv, :propose_address, text, _now, deps) do
    lang = opening_language(conv.language)

    case Parser.parse_address(text,
           previous_line1: conv.line1 || "",
           previous_landmark: conv.landmark
         ) do
      {:error, pincode_error} when pincode_error in [:missing_pincode, :invalid_pincode] ->
        insert_message(conv, "out", "bot", lang, Templates.render(lang, :ask_pincode, %{}))
        {:ok, conv} = transition(conv, %{state: "collecting_details", pending: nil})
        {:ok, step_view(conv, nil, "ask_pincode")}

      {:error, :missing_line1} ->
        insert_message(conv, "out", "bot", lang, Templates.render(lang, :ask_address, %{}))
        {:ok, conv} = transition(conv, %{state: "collecting_details", pending: nil})
        {:ok, step_view(conv, nil, "ask_address")}

      {:ok, %{line1: line1, landmark: landmark, pincode: pincode}} ->
        case serviceable?(pincode, deps) do
          {:ok, :unserviceable} ->
            insert_message(
              conv,
              "out",
              "bot",
              lang,
              Templates.render(lang, :redirect_pincode, %{})
            )

            {:ok, conv} = transition(conv, %{state: "collecting_details", pending: nil})
            {:ok, step_view(conv, :redirect, "redirect")}

          {:ok, :serviceable} ->
            summary = "address update with the shared details"

            insert_message(
              conv,
              "out",
              "bot",
              lang,
              Templates.render(lang, :confirm, %{summary: summary})
            )

            {:ok, conv} =
              transition(conv, %{
                state: "awaiting_confirmation",
                pending: %{"type" => "address"},
                line1: line1,
                landmark: landmark,
                pincode: pincode
              })

            {:ok, step_view(conv, nil, nil)}

          {:error, reason} ->
            {:ok, conv} = transition(conv, %{state: "escalated", owner: "desk", pending: nil})
            {:ok, step_view(conv, :redirect, "escalate:" <> error_code(reason))}
        end
    end
  end

  defp apply_intent(conv, :propose_prepaid, _text, _now, _deps) do
    lang = opening_language(conv.language)
    summary = "switch this shipment to prepaid; the payment link will be shared"

    insert_message(
      conv,
      "out",
      "bot",
      lang,
      Templates.render(lang, :confirm, %{summary: summary})
    )

    {:ok, conv} =
      transition(conv, %{
        state: "awaiting_confirmation",
        pending: %{"type" => "payment_mode", "mode" => "prepaid"}
      })

    {:ok, step_view(conv, nil, nil)}
  end

  defp apply_intent(conv, :promise_request, _text, _now, _deps) do
    lang = opening_language(conv.language)
    insert_message(conv, "out", "bot", lang, Templates.render(lang, :refuse_promise, %{}))
    {:ok, step_view(conv, :no_promise, "no_write")}
  end

  defp apply_intent(conv, :confirm, _text, now, deps) do
    case conv.pending do
      %{"type" => type} when is_binary(type) ->
        execute_confirmed(conv, type, now, deps)

      _ ->
        lang = opening_language(conv.language)
        insert_message(conv, "out", "bot", lang, Templates.render(lang, :unclear, %{}))
        {:ok, step_view(conv, nil, nil)}
    end
  end

  defp apply_intent(conv, :reject, _text, _now, _deps) do
    lang = opening_language(conv.language)
    insert_message(conv, "out", "bot", lang, Templates.render(lang, :ask_slot, %{}))
    {:ok, conv} = transition(conv, %{state: "collecting_details", pending: nil})
    {:ok, step_view(conv, nil, nil)}
  end

  defp apply_intent(conv, :unclear, text, _now, _deps) do
    lang = opening_language(conv.language)
    insert_message(conv, "out", "bot", lang, Templates.render(lang, :unclear, %{}))

    # Off-topic or informational questions get an explicit redirect outcome so
    # evaluation scores them as redirects instead of guessed proposals.
    if Parser.question?(text) do
      {:ok, step_view(conv, :redirect, "redirect")}
    else
      {:ok, step_view(conv, nil, nil)}
    end
  end

  defp apply_intent(conv, _other, _text, _now, _deps) do
    {:ok, step_view(conv, nil, nil)}
  end

  # -- confirmation-gated write execution ------------------------------------

  defp execute_confirmed(conv, type, now, deps) do
    action = Map.fetch!(@action_map, type)

    with :ok <- authorize(conv, type) do
      params = write_params(conv, type, now)
      write_row = persist_write(conv, type, params)

      result =
        execute_write(conv, write_row, deps, fn adapter, opts ->
          call_adapter(adapter, type, conv, params, write_row.idempotency_key, opts)
        end)

      with :ok <- result do
        lang = opening_language(conv.language)
        insert_message(conv, "out", "bot", lang, Templates.render(lang, :write_ack, %{}))
        {:ok, conv} = transition(conv, %{state: "resolved", pending: nil})
        {:ok, step_view(conv, action, "write")}
      else
        {:error, reason} ->
          {:ok, conv} = transition(conv, %{state: "escalated", owner: "desk", pending: nil})
          {:ok, step_view(conv, action, "escalate:" <> error_code(reason))}
      end
    else
      {:error, auth_reason} ->
        {:ok, step_view(conv, nil, "blocked:" <> Atom.to_string(auth_reason))}
    end
  end

  defp authorize(conv, type) do
    action =
      case type do
        "reattempt" -> :reattempt
        "address" -> :address
        "payment_mode" -> :payment_mode
        "rto" -> :rto
        "opt_out" -> :opt_out
      end

    Policy.authorize_write(
      %{
        state: safe_atom(conv.state),
        owner: safe_atom(conv.owner),
        opted_out?: suppressed?(conv.phone_hash),
        confirmed?: true
      },
      action
    )
  end

  defp write_params(conv, "reattempt", now),
    do: %{"date" => reattempt_date(conv, now), "slot" => conv.slot}

  defp write_params(conv, "address", _now),
    do: %{"line1" => conv.line1, "landmark" => conv.landmark, "pincode" => conv.pincode}

  defp write_params(_conv, "payment_mode", _now), do: %{"mode" => "prepaid"}
  defp write_params(_conv, "rto", _now), do: %{"reason" => "never_ordered"}
  defp write_params(_conv, "opt_out", _now), do: %{}

  defp reattempt_date(conv, now) do
    base = Policy.Slots.to_ist_date(now)
    offset = conv.day_offset || 1
    Date.add(base, offset) |> Date.to_iso8601()
  end

  defp call_adapter(adapter, "reattempt", conv, params, key, opts),
    do: adapter.submit_reattempt(conv.awb, params["date"], params["slot"], key, opts)

  defp call_adapter(adapter, "address", conv, params, key, opts),
    do:
      adapter.submit_address(
        conv.awb,
        params["line1"],
        params["landmark"],
        params["pincode"],
        key,
        opts
      )

  defp call_adapter(adapter, "payment_mode", conv, params, key, opts),
    do: adapter.submit_payment_mode(conv.awb, params["mode"], key, opts)

  defp call_adapter(adapter, "rto", conv, params, key, opts),
    do: adapter.submit_rto(conv.awb, params["reason"], key, opts)

  defp call_adapter(adapter, "opt_out", conv, _params, key, opts),
    do: adapter.submit_opt_out(conv.awb, key, opts)

  # Random, content-free key persisted BEFORE the adapter call.
  defp persist_write(conv, type, params) do
    {:ok, write} =
      %TmsWrite{}
      |> TmsWrite.changeset(%{
        conversation_id: conv.id,
        action: type,
        params: params,
        idempotency_key: Tms.new_idempotency_key(),
        status: "queued"
      })
      |> db_insert!()
      |> then(&{:ok, &1})

    write
  end

  defp execute_write(_conv, write, deps, call) do
    adapter = deps[:tms] || Tms
    opts = deps[:tms_opts] || []

    write
    |> TmsWrite.changeset(%{status: "in_flight"})
    |> db_update!()

    case call.(adapter, opts) do
      {:ok, _ack} ->
        write
        |> TmsWrite.changeset(%{status: "succeeded"})
        |> db_update!()

        :ok

      {:error, _reason} ->
        write
        |> TmsWrite.changeset(%{status: "retryable"})
        |> db_update!()

        {:error, :tms_error}
    end
  end

  # -- database helpers -------------------------------------------------------
  # All Repo calls pass `log: false`: SQL debug logging echoes message bodies
  # and address fields, which must never reach logs (CONVENTIONS.md).

  defp db_get_by(schema, clauses), do: Repo.get_by(schema, clauses, log: false)

  defp db_insert!(changeset), do: Repo.insert!(changeset, log: false)

  defp db_update!(changeset), do: Repo.update!(changeset, log: false)

  defp db_all(queryable), do: Repo.all(queryable, log: false)

  defp db_delete_all(queryable), do: Repo.delete_all(queryable, log: false)

  defp db_count(queryable) do
    queryable
    |> Repo.aggregate(:count, log: false)
  end

  @doc """
  Removes persisted rows for the given synthetic evaluation references only:
  conversations/messages/tms_writes by `ref`, opt_outs by phone hash.

  Lets `mix ndr.eval` be rerunnable against the same fixture file. Must never
  be called with real customer data references.
  """
  def reset_eval_refs(entries) do
    refs = entries |> Enum.map(& &1.ref) |> Enum.uniq()
    hashes = entries |> Enum.map(&PhoneHash.hash(&1.phone_ref)) |> Enum.uniq()

    conversation_ids =
      from(c in Conversation, where: c.ref in ^refs, select: c.id)
      |> db_all()

    if conversation_ids != [] do
      db_delete_all(from(m in Message, where: m.conversation_id in ^conversation_ids))
      db_delete_all(from(w in TmsWrite, where: w.conversation_id in ^conversation_ids))
    end

    db_delete_all(from(c in Conversation, where: c.ref in ^refs))
    db_delete_all(from(o in OptOut, where: o.phone_hash in ^hashes))
    :ok
  end


  defp serviceable?(pincode, deps) do
    adapter = deps[:tms] || Tms
    adapter.check_pincode(pincode, deps[:tms_opts] || [])
  end

  defp upsert_opt_out(conv) do
    unless db_get_by(OptOut, phone_hash: conv.phone_hash) do
      %OptOut{}
      |> OptOut.changeset(%{phone_hash: conv.phone_hash, source_ref: conv.ref})
      |> db_insert!()
    end

    :ok
  end

  defp suppressed?(phone_hash), do: not is_nil(db_get_by(OptOut, phone_hash: phone_hash))

  defp terminal_check(conv) do
    if conv.state in @terminal, do: {:error, :terminal}, else: :ok
  end

  defp owner_check(conv) do
    if conv.owner == "desk", do: {:error, :desk_owned}, else: :ok
  end

  defp opening_language(language) do
    case Policy.opening_lang(language) do
      :bilingual -> :bilingual
      lang -> lang
    end
  end

  defp insert_message(conv, direction, sender, language, body) do
    %Message{}
    |> Message.changeset(%{
      conversation_id: conv.id,
      direction: direction,
      sender: sender,
      language: language |> to_string(),
      body: body
    })
    |> db_insert!()

    :ok
  end

  defp transition(conv, attrs) do
    conv
    |> Conversation.changeset(attrs)
    |> db_update!()
    |> then(&{:ok, &1})
  end

  defp step_view(conv, action, behaviour) do
    %{
      conversation_id: conv.id,
      state: conv.state,
      action: action,
      behaviour: behaviour
    }
  end

  defp safe_atom(value) when is_binary(value), do: String.to_atom(value)
  defp safe_atom(value) when is_atom(value), do: value
  defp safe_atom(_), do: :unknown

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code(reason) when is_tuple(reason), do: reason |> elem(0) |> to_string()
  defp error_code(_), do: "unknown"

  # Kept for callers/tests that need counts without touching message bodies.
  def message_count(ref) do
    case db_get_by(Conversation, ref: ref) do
      %Conversation{id: id} ->
        db_count(from(m in Message, where: m.conversation_id == ^id))

      nil ->
        0
    end
  end

  @doc """
  Collected proposal/write details for evaluation: `day_offset`, `slot`,
  `pincode`, `landmark` and `line1`, taken from the conversation row plus its
  latest persisted write params. Field names only are ever reported.
  """
  @spec latest_details(String.t()) :: %{optional(String.t()) => term()}
  def latest_details(ref) do
    case db_get_by(Conversation, ref: ref) do
      %Conversation{} = conv ->
        latest =
          from(w in TmsWrite, where: w.conversation_id == ^conv.id, order_by: [desc: w.inserted_at], limit: 1)
          |> db_all()
          |> List.first()

        params = (latest && latest.params) || %{}

        %{
          "day_offset" => conv.day_offset,
          "slot" => conv.slot,
          "pincode" => conv.pincode,
          "landmark" => conv.landmark,
          "line1" => conv.line1,
          "write_slot" => params["slot"],
          "write_pincode" => params["pincode"],
          "write_landmark" => params["landmark"],
          "write_line1" => params["line1"],
          "write_date" => params["date"]
        }

      nil ->
        %{}
    end
  end

  def write_rows(ref) do
    case db_get_by(Conversation, ref: ref) do
      %Conversation{id: id} ->
        db_all(from(w in TmsWrite, where: w.conversation_id == ^id))

      nil ->
        []
    end
  end
end
