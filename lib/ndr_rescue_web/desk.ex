defmodule NdrRescueWeb.Desk do
  @moduledoc """
  Read helpers and PII masking for the desk screen and the chat simulator.

  The domain context `NdrRescue.Conversations` currently exposes lifecycle
  functions (`open_conversation/2`, `handle_turn/4`, `advance_no_reply/2`,
  `desk_takeover/2`, `reset_eval_refs/1`, `message_count/1`, `write_rows/1`)
  but no public functions for listing conversations, reading messages, posting
  a desk reply, or computing rescued counts. Those context functions are
  missing and should be added in `lib/ndr_rescue/` later. Until then these
  web-layer helpers query the context's schemas directly with `log: false` so
  message bodies, phone hashes and address fields never reach logs, and always
  mask phone/address values before they reach the browser.
  """

  import Ecto.Query

  alias NdrRescue.Conversations.{Conversation, Message, TmsWrite}
  alias NdrRescue.Pii
  alias NdrRescue.Policy
  alias NdrRescue.Repo

  @rescue_actions ["reattempt", "address", "payment_mode"]
  @no_contact_states ["opted_out", "closed_polite"]
  @redacted_phone "<REDACTED_PHONE>"
  @redacted_address "<REDACTED_ADDRESS>"

  @type summary :: %{
          id: integer(),
          ref: String.t(),
          awb: String.t(),
          phone: String.t(),
          language: String.t() | nil,
          state: String.t(),
          owner: String.t(),
          pending_type: String.t() | nil,
          message_count: non_neg_integer(),
          rescued?: boolean()
        }

  @doc "Lists conversations with PII masked and a rescued flag per conversation."
  @spec list_conversations() :: [summary()]
  def list_conversations do
    conversations =
      from(c in Conversation, order_by: [desc: c.inserted_at, desc: c.id], limit: 100)
      |> Repo.all(log: false)

    counts = message_counts_by_conversation()
    rescued_ids = rescued_conversation_ids()

    Enum.map(conversations, fn conv ->
      %{
        id: conv.id,
        ref: conv.ref,
        awb: conv.awb,
        phone: @redacted_phone,
        language: conv.language,
        state: conv.state,
        owner: conv.owner,
        pending_type: pending_type(conv.pending),
        message_count: Map.get(counts, conv.id, 0),
        rescued?: MapSet.member?(rescued_ids, conv.id)
      }
    end)
  end

  @doc "Fetches one conversation by synthetic ref, with phone/address masked."
  @spec get_conversation(String.t() | nil) :: map() | nil
  def get_conversation(ref) when is_binary(ref) and ref != "" do
    case get_conversation_row(ref) do
      nil ->
        nil

      conv ->
        %{
          id: conv.id,
          ref: conv.ref,
          awb: conv.awb,
          phone: @redacted_phone,
          phone_hash: @redacted_phone,
          language: conv.language,
          state: conv.state,
          owner: conv.owner,
          pending_type: pending_type(conv.pending),
          line1: @redacted_address,
          landmark: @redacted_address,
          pincode: @redacted_address,
          slot: conv.slot,
          rescued?: rescued?(conv.id),
          can_reply?: conv.owner == "desk" and conv.state not in @no_contact_states
        }
    end
  end

  def get_conversation(_), do: nil

  @doc "Returns masked message transcript for a conversation id or synthetic ref."
  @spec list_messages(integer() | String.t()) :: [map()]
  def list_messages(conversation_id) when is_integer(conversation_id) do
    from(m in Message, where: m.conversation_id == ^conversation_id, order_by: [asc: m.id])
    |> Repo.all(log: false)
    |> Enum.map(fn msg ->
      %{
        id: msg.id,
        direction: msg.direction,
        sender: msg.sender,
        language: msg.language,
        body: mask(msg.body),
        inserted_at: msg.inserted_at
      }
    end)
  end

  def list_messages(ref) when is_binary(ref) do
    case get_conversation_row(ref) do
      %{id: id} -> list_messages(id)
      nil -> []
    end
  end

  def list_messages(_), do: []

  @doc """
  Returns counts of rescued conversations: distinct conversations with a
  succeeded confirmed `reattempt`, `address` or `payment_mode` (prepaid) write.
  """
  @spec rescued_stats() :: %{
          rescued_count: non_neg_integer(),
          by_action: %{optional(String.t()) => non_neg_integer()}
        }
  def rescued_stats do
    writes =
      from(w in TmsWrite,
        where: w.status == "succeeded" and w.action in ^@rescue_actions,
        select: {w.conversation_id, w.action}
      )
      |> Repo.all(log: false)

    by_action =
      writes
      |> Enum.map(&elem(&1, 1))
      |> Enum.frequencies()
      |> Map.take(@rescue_actions)

    %{
      rescued_count: writes |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length(),
      by_action: by_action
    }
  end

  @doc "Lists persisted TMS writes for a ref with address/phone fields masked."
  @spec list_writes(String.t() | nil) :: [map()]
  def list_writes(ref) when is_binary(ref) and ref != "" do
    case get_conversation_row(ref) do
      nil ->
        []

      %{id: id} ->
        from(w in TmsWrite, where: w.conversation_id == ^id, order_by: [asc: w.id])
        |> Repo.all(log: false)
        |> Enum.map(fn w ->
          %{
            id: w.id,
            action: w.action,
            status: w.status,
            idempotency_key: w.idempotency_key,
            params: Pii.redact_map(w.params || %{})
          }
        end)
    end
  end

  def list_writes(_), do: []

  @doc """
  Posts one guarded desk reply.

  Checks `NdrRescue.Policy.guard_reply/2` (no refund, discount, % off,
  cashback, free delivery, guarantee, or unconfirmed booking claims), desk
  ownership, and STOP/closed-politely suppression before inserting the
  outbound message. Returns `{:ok, masked_message}` or `{:error, reason}`.
  """
  @spec post_desk_reply(String.t() | nil, String.t() | nil) ::
          {:ok, map()}
          | {:error, :not_found | :empty | :not_desk_owned | :opted_out | :forbidden_promise}
  def post_desk_reply(ref, body)
      when is_binary(ref) and ref != "" and is_binary(body) do
    trimmed = String.trim(body)

    cond do
      trimmed == "" ->
        {:error, :empty}

      true ->
        case get_conversation_row(ref) do
          nil ->
            {:error, :not_found}

          conv when conv.state in @no_contact_states ->
            {:error, :opted_out}

          conv when conv.owner != "desk" ->
            {:error, :not_desk_owned}

          conv ->
            confirmed? = succeeded_write?(conv.id)

            case Policy.guard_reply(trimmed, confirmed?: confirmed?) do
              :ok ->
                {:ok, msg} =
                  %Message{}
                  |> Message.changeset(%{
                    conversation_id: conv.id,
                    direction: "out",
                    sender: "desk",
                    language: conv.language || "en",
                    body: trimmed
                  })
                  |> Repo.insert(log: false)

                {:ok,
                 %{
                   id: msg.id,
                   direction: msg.direction,
                   sender: msg.sender,
                   language: msg.language,
                   body: mask(msg.body),
                   inserted_at: msg.inserted_at
                 }}

              {:error, _reason} ->
                {:error, :forbidden_promise}
            end
        end
    end
  end

  def post_desk_reply(_, _), do: {:error, :empty}

  @doc "Masks customer phone numbers, addresses, pincodes and names in text."
  @spec mask(String.t() | nil) :: String.t()
  def mask(text), do: Pii.redact(text)

  defp get_conversation_row(ref) do
    Repo.one(from(c in Conversation, where: c.ref == ^ref), log: false)
  end

  defp rescued?(conversation_id), do: MapSet.member?(rescued_conversation_ids(), conversation_id)

  defp rescued_conversation_ids do
    from(w in TmsWrite,
      where: w.status == "succeeded" and w.action in ^@rescue_actions,
      select: w.conversation_id
    )
    |> Repo.all(log: false)
    |> MapSet.new()
  end

  defp succeeded_write?(conversation_id) do
    from(w in TmsWrite,
      where: w.conversation_id == ^conversation_id and w.status == "succeeded",
      limit: 1
    )
    |> Repo.exists?(log: false)
  end

  defp message_counts_by_conversation do
    from(m in Message,
      group_by: m.conversation_id,
      select: {m.conversation_id, count(m.id)}
    )
    |> Repo.all(log: false)
    |> Map.new()
  end

  defp pending_type(%{"type" => type}) when is_binary(type), do: type
  defp pending_type(_), do: nil
end
