defmodule NdrRescueWeb.DeskLive do
  @moduledoc """
  Ops desk screen: list conversations, inspect masked transcripts, take over,
  send guarded replies, and see rescued counts.
  """

  use NdrRescueWeb, :live_view

  alias NdrRescue.Conversations
  alias NdrRescueWeb.Desk

  @operator "ops-desk"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Desk · NDR Rescue")
     |> assign(:current_scope, nil)
     |> assign(:conversations, Desk.list_conversations())
     |> assign(:stats, Desk.rescued_stats())
     |> assign(:selected_ref, nil)
     |> assign(:conversation, nil)
     |> assign(:messages, [])
     |> assign(:writes, [])
     |> assign(:reply_form, to_form(%{"body" => ""}, as: :reply))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, load_selection(socket, params["ref"])}
  end

  @impl true
  def handle_event("select", %{"ref" => ref}, socket) do
    if Enum.any?(socket.assigns.conversations, &(&1.ref == ref)) do
      {:noreply, push_patch(socket, to: ~p"/desk?ref=#{ref}")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("refresh", _params, socket) do
    {:noreply, reload(socket)}
  end

  def handle_event("takeover", %{"ref" => ref}, socket) do
    case Conversations.desk_takeover(ref, @operator) do
      {:ok, _step} ->
        {:noreply,
         socket
         |> put_flash(:info, "Taken over by desk; bot is now silenced.")
         |> reload()}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Conversation not found.")}
    end
  end

  def handle_event("reply", %{"reply" => %{"body" => body}}, socket) do
    ref = socket.assigns.selected_ref

    case Desk.post_desk_reply(ref, body) do
      {:ok, _message} ->
        {:noreply,
         socket
         |> assign(:reply_form, to_form(%{"body" => ""}, as: :reply))
         |> put_flash(:info, "Desk reply sent.")
         |> reload()}

      {:error, :forbidden_promise} ->
        {:noreply,
         socket
         |> assign(:reply_form, to_form(%{"body" => body}, as: :reply))
         |> put_flash(:error, "Reply blocked: it contains a forbidden promise.")
         |> reload()}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:reply_form, to_form(%{"body" => body}, as: :reply))
         |> put_flash(:error, "Reply not sent (#{error_message(reason)}).")
         |> reload()}
    end
  end

  def handle_event("reply", _params, socket) do
    {:noreply, put_flash(socket, :error, "Please enter a reply.")}
  end

  defp reload(socket) do
    socket
    |> assign(:conversations, Desk.list_conversations())
    |> assign(:stats, Desk.rescued_stats())
    |> load_selection(socket.assigns.selected_ref)
  end

  defp load_selection(socket, nil) do
    assign(socket, selected_ref: nil, conversation: nil, messages: [], writes: [])
  end

  defp load_selection(socket, ref) do
    conv = Desk.get_conversation(ref)

    assign(socket,
      selected_ref: ref,
      conversation: conv,
      messages: (conv && Desk.list_messages(conv.id)) || [],
      writes: Desk.list_writes(ref)
    )
  end

  defp error_message(:empty), do: "empty message"
  defp error_message(:not_found), do: "conversation not found"
  defp error_message(:not_desk_owned), do: "take over first"
  defp error_message(:opted_out), do: "customer opted out or conversation closed"
  defp error_message(reason), do: to_string(reason)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active_tab={:desk}>
      <div class="space-y-6">
        <div class="flex flex-wrap items-end justify-between gap-4">
          <div>
            <p class="text-xs font-semibold uppercase tracking-widest text-primary">NDR Rescue</p>
            <h1 class="mt-1 text-3xl font-semibold tracking-tight">Operations desk</h1>
            <p class="mt-1 text-sm text-base-content/60">
              Conversations, guarded replies and confirmed rescue outcomes · phone and address always masked
            </p>
          </div>
          <div class="flex items-center gap-2">
            <.button id="desk-refresh" phx-click="refresh" variant="primary">
              <.icon name="hero-arrow-path" class="size-4" /> Refresh
            </.button>
            <.button navigate={~p"/simulator"}>
              <.icon name="hero-chat-bubble-left-right" class="size-4" /> Chat simulator
            </.button>
          </div>
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <div class="rounded-2xl border border-base-300 bg-base-100 p-5 shadow-sm">
            <p class="text-xs font-medium uppercase tracking-wider text-base-content/60">Rescued</p>
            <p id="rescued-count" class="mt-2 text-4xl font-semibold text-success">
              {@stats.rescued_count}
            </p>
            <p class="mt-1 text-xs text-base-content/60">
              Confirmed reattempt, address or prepaid write succeeded
            </p>
          </div>
          <div class="rounded-2xl border border-base-300 bg-base-100 p-5 shadow-sm">
            <p class="text-xs font-medium uppercase tracking-wider text-base-content/60">
              Conversations
            </p>
            <p id="conversation-count" class="mt-2 text-4xl font-semibold">
              {length(@conversations)}
            </p>
            <p class="mt-1 text-xs text-base-content/60">Loaded from the conversation engine</p>
          </div>
          <div class="rounded-2xl border border-base-300 bg-base-100 p-5 shadow-sm">
            <p class="text-xs font-medium uppercase tracking-wider text-base-content/60">
              Succeeded writes
            </p>
            <p class="mt-2 text-lg font-semibold">
              Reattempt {@stats.by_action |> Map.get("reattempt", 0)} ·
              Address {@stats.by_action |> Map.get("address", 0)} ·
              Prepaid {@stats.by_action |> Map.get("payment_mode", 0)}
            </p>
            <p class="mt-1 text-xs text-base-content/60">Idempotency-keyed TMS writes only</p>
          </div>
        </div>

        <div class="grid grid-cols-1 gap-6 lg:grid-cols-12">
          <section class="lg:col-span-4 rounded-2xl border border-base-300 bg-base-100 shadow-sm overflow-hidden">
            <div class="border-b border-base-300 px-5 py-4 flex items-center justify-between">
              <h2 class="text-sm font-semibold">Queue</h2>
              <span class="badge badge-sm badge-ghost">{length(@conversations)}</span>
            </div>
            <div id="conversation-list" class="divide-y divide-base-200 max-h-[32rem] overflow-y-auto">
              <%= if @conversations == [] do %>
                <p class="p-6 text-sm text-base-content/60">
                  No conversations yet. Start a synthetic scenario in the <.link
                    navigate={~p"/simulator"}
                    class="link link-primary"
                  >chat simulator</.link>.
                </p>
              <% else %>
                <%= for conv <- @conversations do %>
                  <button
                    id={"select-#{conv.ref}"}
                    phx-click="select"
                    phx-value-ref={conv.ref}
                    class={[
                      "w-full text-left px-5 py-4 transition hover:bg-base-200/70",
                      @selected_ref == conv.ref && "bg-primary/10 ring-1 ring-inset ring-primary/30"
                    ]}
                  >
                    <div class="flex items-center justify-between gap-2">
                      <span class="font-mono text-sm font-semibold">{conv.ref}</span>
                      <span class={[
                        "badge badge-sm",
                        if(conv.state in ["opted_out", "closed_polite"],
                          do: "badge-error",
                          else: if(conv.state == "resolved", do: "badge-success", else: "badge-ghost")
                        )
                      ]}>{conv.state}</span>
                    </div>
                    <div class="mt-2 flex flex-wrap items-center gap-2 text-xs text-base-content/60">
                      <span>{conv.phone}</span>
                      <span>·</span>
                      <span>{conv.language || "unknown"}</span>
                      <span>·</span>
                      <span>{conv.owner}</span>
                      <span>·</span>
                      <span>{conv.message_count} messages</span>
                      <%= if conv.rescued? do %>
                        <span class="badge badge-xs badge-success">rescued</span>
                      <% end %>
                    </div>
                  </button>
                <% end %>
              <% end %>
            </div>
          </section>

          <section class="lg:col-span-8 rounded-2xl border border-base-300 bg-base-100 shadow-sm overflow-hidden">
            <%= if @conversation == nil do %>
              <div class="flex h-full min-h-[24rem] flex-col items-center justify-center p-10 text-center">
                <.icon name="hero-inbox" class="size-10 text-base-content/30" />
                <h2 class="mt-4 text-lg font-semibold">Select a conversation</h2>
                <p class="mt-1 max-w-sm text-sm text-base-content/60">
                  Choose a conversation from the queue to read the masked transcript,
                  take over from the bot, or send a policy-checked reply.
                </p>
              </div>
            <% else %>
              <div class="border-b border-base-300 px-5 py-4 flex flex-wrap items-center justify-between gap-3">
                <div>
                  <h2 id="selected-ref" class="text-base font-semibold">{@conversation.ref}</h2>
                  <p class="text-xs text-base-content/60">
                    AWB {@conversation.awb} · {@conversation.phone} · {@conversation.language ||
                      "unknown"}
                  </p>
                </div>
                <div class="flex items-center gap-2">
                  <span class="badge badge-ghost">{@conversation.state}</span>
                  <span class={[
                    "badge",
                    if(@conversation.owner == "desk", do: "badge-info", else: "badge-ghost")
                  ]}>{@conversation.owner}</span>
                  <%= if @conversation.owner != "desk" and @conversation.state not in ["opted_out", "closed_polite"] do %>
                    <.button
                      id={"takeover-#{@conversation.ref}"}
                      phx-click="takeover"
                      phx-value-ref={@conversation.ref}
                    >
                      <.icon name="hero-hand-raised" class="size-4" /> Take over
                    </.button>
                  <% end %>
                </div>
              </div>

              <div class="px-5 py-3 border-b border-base-200 bg-base-200/40 text-xs text-base-content/70 flex flex-wrap gap-x-5 gap-y-1">
                <span>Pending: {@conversation.pending_type || "none"}</span>
                <span>Address: <span class="font-mono">{@conversation.line1}</span></span>
                <span>Landmark: <span class="font-mono">{@conversation.landmark}</span></span>
                <span>Pincode: <span class="font-mono">{@conversation.pincode}</span></span>
                <%= if @conversation.rescued? do %>
                  <span class="font-semibold text-success">Rescued</span>
                <% end %>
              </div>

              <div id="transcript" class="p-5 space-y-3 max-h-[26rem] overflow-y-auto bg-base-100/40">
                <%= if @messages == [] do %>
                  <p class="text-sm text-base-content/60">No messages recorded yet.</p>
                <% else %>
                  <%= for msg <- @messages do %>
                    <div class={[
                      "flex",
                      if(msg.sender == "customer", do: "justify-start", else: "justify-end")
                    ]}>
                      <div class={[
                        "max-w-[78%] rounded-2xl px-4 py-2.5 text-sm shadow-sm",
                        if(msg.sender == "customer",
                          do: "bg-base-200 text-base-content",
                          else:
                            if(msg.sender == "desk",
                              do: "bg-success/15 text-base-content border border-success/30",
                              else: "bg-primary/10 text-base-content border border-primary/25"
                            )
                        )
                      ]}>
                        <p class="text-[10px] font-semibold uppercase tracking-wider opacity-60">
                          {msg.sender}
                        </p>
                        <p class="whitespace-pre-wrap break-words">{msg.body}</p>
                      </div>
                    </div>
                  <% end %>
                <% end %>
              </div>

              <div class="border-t border-base-300 p-5 space-y-4">
                <%= cond do %>
                  <% @conversation.state in ["opted_out", "closed_polite"] -> %>
                    <p id="reply-blocked" class="text-sm text-error">
                      No further messages: this customer opted out or the conversation was closed politely.
                    </p>
                  <% @conversation.owner != "desk" -> %>
                    <p id="takeover-notice" class="text-sm text-base-content/60">
                      Take over from the bot to reply. Replies are checked with <code class="font-mono">Policy.guard_reply/2</code>.
                    </p>
                  <% true -> %>
                    <.form for={@reply_form} id="desk-reply-form" phx-submit="reply">
                      <.input
                        field={@reply_form[:body]}
                        type="textarea"
                        id="desk-reply-body"
                        label="Desk reply"
                        rows={3}
                        placeholder="Reply without refunds, discounts, % off, cashback or free delivery…"
                      />
                      <.button id="desk-reply-submit" variant="primary">Send reply</.button>
                    </.form>
                <% end %>

                <%= if @writes != [] do %>
                  <div class="border-t border-base-200 pt-3">
                    <p class="text-xs font-semibold uppercase tracking-wider text-base-content/60">
                      Persisted TMS writes
                    </p>
                    <div id="desk-writes" class="mt-2 space-y-1.5">
                      <%= for write <- @writes do %>
                        <div class="flex flex-wrap items-center gap-2 text-xs font-mono">
                          <span class="badge badge-xs badge-ghost">{write.action}</span>
                          <span>{write.status}</span>
                          <span class="text-base-content/50">{write.idempotency_key}</span>
                        </div>
                      <% end %>
                    </div>
                  </div>
                <% end %>
              </div>
            <% end %>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
