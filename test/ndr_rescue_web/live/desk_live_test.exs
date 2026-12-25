defmodule NdrRescueWeb.DeskLiveTest do
  use NdrRescueWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias NdrRescue.Conversations
  alias NdrRescue.Conversations.EvalTms

  @now ~U[2025-12-22T04:30:00Z]
  @deps %{tms: EvalTms, tms_opts: []}

  setup do
    start_supervised!(%{
      id: :web_desk_live_eval_tms,
      start: {EvalTms, :start, [[serviceable: ["560095"]]]}
    })

    :ok
  end

  test "lists conversations, shows rescued count and allows selection", %{conn: conn} do
    Conversations.open_conversation(
      %{ref: "desk-live-1", phone_ref: "desk-live-cust-1", language: "en"},
      @now
    )

    {:ok, _} = Conversations.handle_turn("desk-live-1", "tomorrow morning", @now, @deps)
    {:ok, _} = Conversations.handle_turn("desk-live-1", "yes", @now, @deps)

    {:ok, view, _html} = live(conn, ~p"/desk")

    assert has_element?(view, "#rescued-count", "1")
    assert has_element?(view, "#conversation-count", "1")
    assert has_element?(view, "#select-desk-live-1")

    render_click(element(view, "#select-desk-live-1"))
    assert has_element?(view, "#selected-ref", "desk-live-1")
    assert has_element?(view, "#transcript")
    assert has_element?(view, "#desk-writes")
    assert has_element?(view, "#takeover-notice")
  end

  test "takeover and guarded desk reply with masked phone and address", %{conn: conn} do
    Conversations.open_conversation(
      %{ref: "desk-live-2", phone_ref: "desk-live-cust-2", language: "hinglish"},
      @now
    )

    {:ok, view, _html} = live(conn, ~p"/desk?ref=desk-live-2")

    assert has_element?(view, "#takeover-desk-live-2")
    render_click(element(view, "#takeover-desk-live-2"))
    assert has_element?(view, "#desk-reply-form")
    assert has_element?(view, "#desk-reply-body")

    render_submit(element(view, "#desk-reply-form"), %{
      "reply" => %{"body" => "We cannot offer a refund."}
    })

    assert has_element?(view, "#flash-group", "Reply blocked")

    render_submit(element(view, "#desk-reply-form"), %{
      "reply" => %{"body" => "Please share a morning or afternoon slot."}
    })

    assert has_element?(view, "#transcript", "Please share a morning or afternoon slot.")
    assert has_element?(view, "#flash-group", "Desk reply sent.")
  end

  test "masks phone and address values in rendered desk screen", %{conn: conn} do
    Conversations.open_conversation(
      %{ref: "desk-live-3", phone_ref: "desk-live-cust-3", language: "hinglish"},
      @now
    )

    {:ok, _} =
      Conversations.handle_turn(
        "desk-live-3",
        "New address Flat 7C Green Gate landmark near bakery pincode 560095",
        @now,
        @deps
      )

    {:ok, view, _html} = live(conn, ~p"/desk?ref=desk-live-3")

    assert has_element?(view, "#select-desk-live-3", "<REDACTED_PHONE>")
    assert has_element?(view, "#transcript", "<REDACTED_ADDRESS>")
    refute has_element?(view, "#transcript", "560095")
  end
end
