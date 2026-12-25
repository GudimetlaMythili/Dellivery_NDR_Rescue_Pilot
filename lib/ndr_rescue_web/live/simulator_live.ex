defmodule NdrRescueWeb.SimulatorLive do
  @moduledoc """
  Simulated customer chat driven by synthetic scenarios and the in-process
  `NdrRescue.Conversations.EvalTms` stub (no network, no real customer data).

  Uses `NdrRescue.Conversations.open_conversation/2`, `handle_turn/4` and
  `reset_eval_refs/1` so the engine, policy and stub TMS behave exactly as in
  evaluation runs. Transcripts are masked via `NdrRescueWeb.Desk`.
  """

  use NdrRescueWeb, :live_view

  alias NdrRescue.Conversations
  alias NdrRescue.Conversations.EvalTms
  alias NdrRescueWeb.Desk

  @now ~U[2025-12-22T04:30:00Z]
  @deps %{tms: EvalTms, tms_opts: []}
  @serviceable_pincodes ["560095"]

  @scenarios [
    %{
      ref: "sim-en-slot",
      phone_ref: "sim-phone-1",
      language: "en",
      title: "English · slot proposal",
      hint: "Try “tomorrow morning” then “yes”"
    },
    %{
      ref: "sim-hinglish-address",
      phone_ref: "sim-phone-2",
      language: "hinglish",
      title: "Hinglish · corrected address",
      hint: "Try a new address with pincode 560095, then “haan”"
    },
    %{
      ref: "sim-ta-stop",
      phone_ref: "sim-phone-3",
      language: "ta",
      title: "Tamil · STOP opt-out",
      hint: "Try “STOP” for customer-level opt-out"
    },
    %{
      ref: "sim-en-polite",
      phone_ref: "sim-phone-4",
      language: "en",
      title: "English · close politely",
      hint: "Try “stop wasting my time” (not an opt-out)"
    }
  ]

  @presets [
    "tomorrow morning",
    "yes",
    "prepaid",
    "New address Flat 7C Green Gate landmark near bakery pincode 560095",
    "STOP",
    "stop wasting my time"
  ]

  @impl true
  def mount(_params, _session, socket) do
    EvalTms.start(serviceable: @serviceable_pincodes)

    {:ok,
     socket
     |> assign(:page_title, "Chat simulator · NDR Rescue")
     |> assign(:current_scope, nil)
     |> assign(:redacted_phone, "<REDACTED_PHONE>")
     |> assign(:scenarios, @scenarios)
     |> assign(:presets, @presets)
     |> assign(:active_ref, nil)
     |> assign(:active_scenario, nil)
     |> assign(:step, nil)
     |> assign(:messages, [])
     |> assign(:writes, [])
     |> assign(:stats, Desk.rescued_stats())
     |> assign(:chat_form, to_form(%{"body" => ""}, as: :chat))}
  end

  @impl true
  def handle_event("start_scenario", %{"ref" => ref}, socket) do
    case Enum.find(socket.assigns.scenarios, &(&1.ref == ref)) do
      nil ->
        {:noreply, put_flash(socket, :error, "Unknown synthetic scenario.")}

      scenario ->
        attrs = %{
          ref: scenario.ref,
          phone_ref: scenario.phone_ref,
          language: scenario.language
        }

        case Conversations.open_conversation(attrs, @now) do
          {:ok, step} ->
            {:noreply,
             socket
             |> assign(:active_ref, scenario.ref)
             |> assign(:active_scenario, scenario)
             |> assign(:step, step)
             |> assign(:chat_form, to_form(%{"body" => ""}, as: :chat))
             |> refresh_data()}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, "Could not open the synthetic scenario.")}
        end
    end
  end

  def handle_event("send_turn", %{"chat" => %{"body" => body}}, socket) do
    run_turn(socket, body)
  end

  def handle_event("send_turn", _params, socket) do
    {:noreply, put_flash(socket, :error, "Please enter a customer message.")}
  end

  def handle_event("preset_turn", %{"text" => text}, socket) do
    run_turn(socket, text)
  end

  def handle_event("reset", _params, socket) do
    Conversations.reset_eval_refs(@scenarios)
    EvalTms.reset(serviceable: @serviceable_pincodes)

    {:noreply,
     socket
     |> assign(:active_ref, nil)
     |> assign(:active_scenario, nil)
     |> assign(:step, nil)
     |> assign(:chat_form, to_form(%{"body" => ""}, as: :chat))
     |> put_flash(:info, "Synthetic scenarios and stub TMS reset.")
     |> refresh_data()}
  end

  defp run_turn(socket, text) when is_binary(text) do
    case String.trim(text) do
      "" ->
        {:noreply, put_flash(socket, :error, "Please enter a customer message.")}

      trimmed ->
        case socket.assigns.active_ref do
          nil ->
            {:noreply, put_flash(socket, :error, "Start a scenario first.")}

          ref ->
            case Conversations.handle_turn(ref, trimmed, @now, @deps) do
              {:ok, step} ->
                {:noreply,
                 socket
                 |> assign(:step, step)
                 |> assign(:chat_form, to_form(%{"body" => ""}, as: :chat))
                 |> refresh_data()}

              {:error, reason} ->
                {:noreply,
                 socket
                 |> assign(:chat_form, to_form(%{"body" => trimmed}, as: :chat))
                 |> put_flash(:error, "Turn rejected: #{error_message(reason)}")
                 |> refresh_data()}
            end
        end
    end
  end

  defp run_turn(socket, _text), do: {:noreply, socket}

  defp refresh_data(socket) do
    ref = socket.assigns.active_ref

    socket
    |> assign(:messages, (ref && Desk.list_messages(ref)) || [])
    |> assign(:writes, Desk.list_writes(ref))
    |> assign(:stats, Desk.rescued_stats())
  end

  defp error_message(:terminal), do: "conversation already closed"
  defp error_message(:desk_owned), do: "desk owns this conversation"
  defp error_message(reason), do: to_string(reason)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active_tab={:simulator}>
      <div class="space-y-6">
        <div class="flex flex-wrap items-end justify-between gap-4">
          <div>
            <p class="text-xs font-semibold uppercase tracking-widest text-primary">NDR Rescue</p>
            <h1 class="mt-1 text-3xl font-semibold tracking-tight">Customer chat simulator</h1>
            <p class="mt-1 text-sm text-base-content/60">
              Synthetic scenarios · in-process stub TMS · deterministic policy rules · masked transcript
            </p>
          </div>
          <div class="flex items-center gap-2">
            <.button id="simulator-reset" phx-click="reset">
              <.icon name="hero-arrow-uturn-left" class="size-4" /> Reset scenarios
            </.button>
            <.button navigate={~p"/desk"} variant="primary">
              <.icon name="hero-clipboard-document-list" class="size-4" /> Open desk
            </.button>
          </div>
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <div class="rounded-2xl border border-base-300 bg-base-100 p-4 shadow-sm">
            <p class="text-xs font-medium uppercase tracking-wider text-base-content/60">
              Stub TMS writes
            </p>
            <p id="stub-write-count" class="mt-1 text-3xl font-semibold">{length(@writes)}</p>
          </div>
          <div class="rounded-2xl border border-base-300 bg-base-100 p-4 shadow-sm">
            <p class="text-xs font-medium uppercase tracking-wider text-base-content/60">Rescued</p>
            <p class="mt-1 text-3xl font-semibold text-success">{@stats.rescued_count}</p>
          </div>
          <div class="rounded-2xl border border-base-300 bg-base-100 p-4 shadow-sm">
            <p class="text-xs font-medium uppercase tracking-wider text-base-content/60">
              Active state
            </p>
            <p id="active-state" class="mt-1 text-lg font-semibold">
              {if @step, do: @step.state, else: "none"}
            </p>
          </div>
        </div>

        <div class="grid grid-cols-1 gap-6 lg:grid-cols-12">
          <section class="lg:col-span-4 space-y-3">
            <h2 class="text-sm font-semibold px-1">Synthetic scenarios</h2>
            <div id="scenario-list" class="space-y-2">
              <%= for scenario <- @scenarios do %>
                <button
                  id={"scenario-#{scenario.ref}"}
                  phx-click="start_scenario"
                  phx-value-ref={scenario.ref}
                  class={[
                    "w-full text-left rounded-2xl border p-4 transition hover:border-primary/60 hover:shadow-sm",
                    if(@active_ref == scenario.ref,
                      do: "border-primary bg-primary/10",
                      else: "border-base-300 bg-base-100"
                    )
                  ]}
                >
                  <div class="flex items-center justify-between gap-2">
                    <span class="text-sm font-semibold">{scenario.title}</span>
                    <span class="badge badge-xs badge-ghost">{scenario.language}</span>
                  </div>
                  <p class="mt-1 text-xs text-base-content/60">{scenario.hint}</p>
                  <p class="mt-1 text-[11px] font-mono text-base-content/50">
                    {scenario.ref} · {@redacted_phone}
                  </p>
                </button>
              <% end %>
            </div>
          </section>

          <section class="lg:col-span-8 rounded-2xl border border-base-300 bg-base-100 shadow-sm overflow-hidden">
            <%= if @active_ref == nil do %>
              <div class="flex h-full min-h-[26rem] flex-col items-center justify-center p-10 text-center">
                <.icon name="hero-chat-bubble-left-right" class="size-10 text-base-content/30" />
                <h2 class="mt-4 text-lg font-semibold">Pick a scenario to start chatting</h2>
                <p class="mt-1 max-w-sm text-sm text-base-content/60">
                  The opening message, policy decisions and TMS writes are produced by
                  <code class="font-mono">NdrRescue.Conversations</code> against the stub adapter.
                </p>
              </div>
            <% else %>
              <div class="border-b border-base-300 px-5 py-4 flex flex-wrap items-center justify-between gap-2">
                <div>
                  <h2 id="active-ref" class="text-base font-semibold">{@active_scenario.title}</h2>
                  <p class="text-xs text-base-content/60">
                    {@active_ref} · {@redacted_phone} · {@active_scenario.language}
                  </p>
                </div>
                <%= if @step do %>
                  <div class="flex items-center gap-2 text-xs font-mono">
                    <span class="badge badge-sm badge-ghost">{@step.state}</span>
                    <%= if @step.action do %>
                      <span class="badge badge-sm badge-info">{@step.action}</span>
                    <% end %>
                    <%= if @step.behaviour do %>
                      <span class="text-base-content/60">{@step.behaviour}</span>
                    <% end %>
                  </div>
                <% end %>
              </div>

              <div
                id="simulator-transcript"
                class="p-5 space-y-3 max-h-[24rem] overflow-y-auto bg-base-100/40"
              >
                <%= for msg <- @messages do %>
                  <div class={[
                    "flex",
                    if(msg.sender == "customer", do: "justify-end", else: "justify-start")
                  ]}>
                    <div class={[
                      "max-w-[78%] rounded-2xl px-4 py-2.5 text-sm shadow-sm",
                      if(msg.sender == "customer",
                        do: "bg-primary text-primary-content",
                        else: "bg-base-200 text-base-content"
                      )
                    ]}>
                      <p class="text-[10px] font-semibold uppercase tracking-wider opacity-70">
                        {msg.sender}
                      </p>
                      <p class="whitespace-pre-wrap break-words">{msg.body}</p>
                    </div>
                  </div>
                <% end %>
              </div>

              <div class="border-t border-base-300 p-5 space-y-3">
                <div id="preset-turns" class="flex flex-wrap gap-2">
                  <%= for text <- @presets do %>
                    <button
                      id={"preset-#{String.downcase(text) |> String.replace(~r/[^a-z0-9]+/, "-")}"}
                      phx-click="preset_turn"
                      phx-value-text={text}
                      class="btn btn-xs btn-soft hover:btn-primary transition"
                    >
                      {text}
                    </button>
                  <% end %>
                </div>

                <.form for={@chat_form} id="chat-form" phx-submit="send_turn">
                  <.input
                    field={@chat_form[:body]}
                    type="text"
                    id="chat-body"
                    label="Customer message"
                    placeholder="Type a customer reply…"
                  />
                  <.button id="chat-submit" variant="primary">Send as customer</.button>
                </.form>

                <%= if @writes != [] do %>
                  <div class="border-t border-base-200 pt-3">
                    <p class="text-xs font-semibold uppercase tracking-wider text-base-content/60">
                      Stub TMS writes (masked)
                    </p>
                    <div id="stub-writes" class="mt-2 space-y-1">
                      <%= for write <- @writes do %>
                        <div class="flex flex-wrap items-center gap-2 text-xs font-mono">
                          <span class="badge badge-xs badge-ghost">{write.action}</span>
                          <span>{write.status}</span>
                          <span class="text-base-content/50">{write.idempotency_key}</span>
                          <span class="text-base-content/60">{inspect(write.params)}</span>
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
