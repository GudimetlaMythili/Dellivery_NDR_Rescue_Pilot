defmodule NdrRescueWeb.SimulatorLiveTest do
  use NdrRescueWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias NdrRescue.Conversations
  alias NdrRescue.Conversations.EvalTms

  setup do
    start_supervised!(%{
      id: :web_simulator_live_eval_tms,
      start: {EvalTms, :start, [[serviceable: ["560095"]]]}
    })

    on_exit(fn -> Conversations.reset_eval_refs(refs()) end)

    :ok
  end

  test "opens a synthetic scenario, drives a confirmed reattempt on the stub TMS", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/simulator")

    assert has_element?(view, "#scenario-sim-en-slot")
    assert has_element?(view, "#stub-write-count", "0")

    render_click(element(view, "#scenario-sim-en-slot"))
    assert has_element?(view, "#active-ref", "English · slot proposal")
    assert has_element?(view, "#active-state", "awaiting_reply")
    assert [] == EvalTms.writes()

    render_submit(element(view, "#chat-form"), %{"chat" => %{"body" => "tomorrow morning"}})
    assert has_element?(view, "#active-state", "awaiting_confirmation")
    assert [] == EvalTms.writes()

    render_submit(element(view, "#chat-form"), %{"chat" => %{"body" => "yes"}})
    assert has_element?(view, "#active-state", "resolved")
    assert has_element?(view, "#stub-write-count", "1")
    assert has_element?(view, "#stub-writes", "reattempt")

    [write] = EvalTms.writes()
    assert write.action == :reattempt
    assert String.starts_with?(write.idempotency_key, "ndr_")
  end

  test "supports STOP opt-out and close_polite scenarios without mixing them", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/simulator")

    render_click(element(view, "#scenario-sim-en-polite"))
    render_submit(element(view, "#chat-form"), %{"chat" => %{"body" => "stop wasting my time"}})
    assert has_element?(view, "#active-state", "closed_polite")
    assert [] == EvalTms.writes()

    render_click(element(view, "#scenario-sim-ta-stop"))
    render_submit(element(view, "#chat-form"), %{"chat" => %{"body" => "STOP"}})
    assert has_element?(view, "#active-state", "opted_out")
    assert has_element?(view, "#stub-writes", "opt_out")
  end

  test "reset clears synthetic state and stub writes", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/simulator")

    render_click(element(view, "#scenario-sim-en-slot"))
    render_submit(element(view, "#chat-form"), %{"chat" => %{"body" => "prepaid"}})
    render_submit(element(view, "#chat-form"), %{"chat" => %{"body" => "yes"}})
    assert has_element?(view, "#stub-write-count", "1")

    render_click(element(view, "#simulator-reset"))
    assert has_element?(view, "#stub-write-count", "0")
    assert [] == EvalTms.writes()
    assert has_element?(view, "#active-state", "none")
  end

  defp refs do
    [
      %{ref: "sim-en-slot", phone_ref: "sim-phone-1"},
      %{ref: "sim-hinglish-address", phone_ref: "sim-phone-2"},
      %{ref: "sim-ta-stop", phone_ref: "sim-phone-3"},
      %{ref: "sim-en-polite", phone_ref: "sim-phone-4"}
    ]
  end
end
