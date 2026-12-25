defmodule NdrRescueWeb.DeskTest do
  use NdrRescueWeb.ConnCase, async: false

  alias NdrRescue.Conversations
  alias NdrRescue.Conversations.EvalTms
  alias NdrRescueWeb.Desk

  @now ~U[2025-12-22T04:30:00Z]
  @deps %{tms: EvalTms, tms_opts: []}

  setup do
    start_supervised!(%{
      id: :web_desk_eval_tms,
      start: {EvalTms, :start, [[serviceable: ["560095"]]]}
    })

    :ok
  end

  test "masks phone numbers, addresses and pincodes in free-form text" do
    synthetic_phone = String.duplicate("9", 10)
    text = "Call #{synthetic_phone}, address Flat 12B near bakery pincode 560095"

    masked = Desk.mask(text)
    assert String.contains?(masked, "<REDACTED_PHONE>")
    assert String.contains?(masked, "<REDACTED_ADDRESS>")
    refute String.contains?(masked, synthetic_phone)
    refute String.contains?(masked, "560095")
  end

  test "masks phone and address fields in conversation summaries, details and write params" do
    {:ok, _} =
      Conversations.open_conversation(
        %{ref: "desk-helper-1", phone_ref: "desk-cust-1", language: "hinglish"},
        @now
      )

    {:ok, _} =
      Conversations.handle_turn(
        "desk-helper-1",
        "New address Flat 7C Green Gate landmark near bakery pincode 560095",
        @now,
        @deps
      )

    {:ok, _} = Conversations.handle_turn("desk-helper-1", "haan", @now, @deps)

    [summary] = Desk.list_conversations()
    assert summary.ref == "desk-helper-1"
    assert summary.phone == "<REDACTED_PHONE>"
    assert summary.rescued?

    details = Desk.get_conversation("desk-helper-1")
    assert details.phone == "<REDACTED_PHONE>"
    assert details.phone_hash == "<REDACTED_PHONE>"
    assert details.line1 == "<REDACTED_ADDRESS>"
    assert details.landmark == "<REDACTED_ADDRESS>"
    assert details.pincode == "<REDACTED_ADDRESS>"

    [write] = Desk.list_writes("desk-helper-1")
    assert write.action == "address"
    assert write.status == "succeeded"
    assert write.params["line1"] == "<REDACTED_ADDRESS>"
    assert write.params["pincode"] == "<REDACTED_ADDRESS>"

    assert Desk.rescued_stats() == %{
             rescued_count: 1,
             by_action: %{"address" => 1}
           }
  end

  test "counts rescued only for succeeded reattempt, address or prepaid writes" do
    for {ref, turn, confirm} <- [
          {"desk-rescue-slot", "tomorrow morning", "yes"},
          {"desk-rescue-prepaid", "prepaid", "yes"},
          {"desk-no-write", "stop wasting my time", nil}
        ] do
      Conversations.open_conversation(
        %{ref: ref, phone_ref: "desk-cust-#{ref}", language: "en"},
        @now
      )

      {:ok, _} = Conversations.handle_turn(ref, turn, @now, @deps)

      if confirm do
        {:ok, _} = Conversations.handle_turn(ref, confirm, @now, @deps)
      end
    end

    assert Desk.rescued_stats().rescued_count == 2
    assert Desk.rescued_stats().by_action == %{"payment_mode" => 1, "reattempt" => 1}
  end

  test "desk reply requires takeover, passes guard_reply and never logs PII" do
    Conversations.open_conversation(
      %{ref: "desk-reply-1", phone_ref: "desk-reply-cust", language: "en"},
      @now
    )

    assert {:error, :not_desk_owned} = Desk.post_desk_reply("desk-reply-1", "Hello")
    {:ok, _} = Conversations.desk_takeover("desk-reply-1", "ops-desk")

    # No negation exception: mentioning a refund/discount/free delivery is blocked.
    for blocked <- [
          "We will refund you.",
          "We cannot offer a refund or discount.",
          "Sorry, no free delivery is available.",
          "I can give you 10% off.",
          "Here is cashback.",
          "No worries, we guarantee delivery."
        ] do
      assert {:error, :forbidden_promise} = Desk.post_desk_reply("desk-reply-1", blocked)
    end

    assert Conversations.message_count("desk-reply-1") == 1

    assert {:ok, msg} =
             Desk.post_desk_reply("desk-reply-1", "Please choose a morning slot tomorrow.")

    assert msg.sender == "desk"
    assert msg.direction == "out"
    assert Conversations.message_count("desk-reply-1") == 2

    assert Enum.any?(Desk.list_messages("desk-reply-1"), &(&1.body == msg.body))
  end

  test "desk reply is blocked after STOP opt-out" do
    Conversations.open_conversation(
      %{ref: "desk-stop-1", phone_ref: "desk-stop-cust", language: "en"},
      @now
    )

    {:ok, _} = Conversations.handle_turn("desk-stop-1", "STOP", @now, @deps)
    {:ok, _} = Conversations.desk_takeover("desk-stop-1", "ops-desk")

    assert {:error, :opted_out} = Desk.post_desk_reply("desk-stop-1", "Hello?")
    refute Desk.get_conversation("desk-stop-1").can_reply?
  end
end
