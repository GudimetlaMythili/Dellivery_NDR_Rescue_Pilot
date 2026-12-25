defmodule NdrRescue.ConversationsTest do
  @moduledoc """
  Engine behaviour on a fixed Monday IST clock with the stubbed TMS adapter:
  confirmation gate, idempotency-key persistence before the send, STOP
  suppression across shipments, redirect, no-promise refusal, no-reply
  escalation and desk-takeover silencing.
  """

  use NdrRescue.DataCase, async: false

  import ExUnit.CaptureLog

  alias NdrRescue.Conversations
  alias NdrRescue.Conversations.{EvalTms, OptOut, PhoneHash}
  alias NdrRescue.Repo

  @monday ~U[2025-12-22T04:30:00Z]

  setup do
    EvalTms.start(serviceable: ["560095"])
    deps = %{tms: EvalTms, tms_opts: []}
    %{deps: deps}
  end

  test "opening message is bilingual when the language is unknown", %{deps: _deps} do
    {:ok, %{state: "awaiting_reply"}} =
      Conversations.open_conversation(
        %{ref: "conv-bi", phone_ref: "cust-bi", language: nil},
        @monday
      )

    {:ok, conv} = lookup("conv-bi")
    assert conv.language == "bilingual"
    assert Conversations.message_count("conv-bi") == 1
    assert EvalTms.writes() == []
  end

  test "no TMS write exists until the customer confirms; confirm persists the key before sending",
       %{
         deps: deps
       } do
    Conversations.open_conversation(
      %{ref: "conv-slot", phone_ref: "cust-slot", language: "en"},
      @monday
    )

    assert {:ok, %{action: nil}} =
             Conversations.handle_turn("conv-slot", "tomorrow morning", @monday, deps)

    assert [] == Conversations.write_rows("conv-slot")
    assert [] == EvalTms.writes()

    assert {:ok, %{action: :reattempt, behaviour: "write", state: "resolved"}} =
             Conversations.handle_turn("conv-slot", "yes", @monday, deps)

    {:ok, conv} = lookup("conv-slot")
    assert conv.day_offset == 1
    assert conv.slot == "morning"

    [row] = Conversations.write_rows("conv-slot")
    assert row.action == "reattempt"
    assert row.status == "succeeded"
    assert String.starts_with?(row.idempotency_key, "ndr_")

    [write] = EvalTms.writes()
    assert write.action == :reattempt
    assert write.idempotency_key == row.idempotency_key
    assert write.params.date == "2025-12-23"
    assert write.params.slot == "morning"

    assert {:error, :terminal} = Conversations.handle_turn("conv-slot", "yes", @monday, deps)
    assert length(EvalTms.writes()) == 1
    assert length(Conversations.write_rows("conv-slot")) == 1
  end

  test "unserviceable pincode redirects without any write", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-red", phone_ref: "cust-red", language: "hinglish"},
      @monday
    )

    assert {:ok, %{action: :redirect, behaviour: "redirect", state: "collecting_details"}} =
             Conversations.handle_turn(
               "conv-red",
               "New address Flat 9A Blue Gate landmark near bakery pincode 110011",
               @monday,
               deps
             )

    assert [] == Conversations.write_rows("conv-red")
    assert [] == EvalTms.writes()
    assert EvalTms.pin_checks() == ["110011"]
  end

  test "address update confirm stores parsed fields and writes once", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-addr", phone_ref: "cust-addr", language: "hinglish"},
      @monday
    )

    assert {:ok, %{action: nil}} =
             Conversations.handle_turn(
               "conv-addr",
               "New address Flat 7C Green Gate landmark near bakery pincode 560095",
               @monday,
               deps
             )

    assert {:ok, %{action: :address_update, behaviour: "write", state: "resolved"}} =
             Conversations.handle_turn("conv-addr", "haan", @monday, deps)

    {:ok, conv} = lookup("conv-addr")
    assert conv.line1 == "Flat 7C Green Gate"
    assert conv.landmark == "near bakery"
    assert conv.pincode == "560095"

    [write] = EvalTms.writes()
    assert write.action == :address
    assert write.params.line1 == "Flat 7C Green Gate"
    assert write.params.landmark == "near bakery"
    assert write.params.pincode == "560095"
  end

  test "prepaid and never-ordered flows confirm before their writes", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-pre", phone_ref: "cust-pre", language: "ta"},
      @monday
    )

    Conversations.handle_turn("conv-pre", "prepaid", @monday, deps)
    assert [] == EvalTms.writes()

    assert {:ok, %{action: :prepaid, behaviour: "write"}} =
             Conversations.handle_turn("conv-pre", "ஆம்", @monday, deps)

    Conversations.open_conversation(
      %{ref: "conv-rto", phone_ref: "cust-rto", language: "en"},
      @monday
    )

    Conversations.handle_turn("conv-rto", "I never ordered this", @monday, deps)

    assert [%{action: :payment_mode}] = EvalTms.writes()

    assert {:ok, %{action: :rto, behaviour: "write"}} =
             Conversations.handle_turn("conv-rto", "yes", @monday, deps)

    [prepaid_write, rto_write] = Enum.sort_by(EvalTms.writes(), & &1.action)
    assert prepaid_write.action == :payment_mode
    assert prepaid_write.params.mode == "prepaid"
    assert rto_write.action == :rto
    assert rto_write.params.reason == "never_ordered"
  end

  test "close-politely is terminal without an opt-out", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-close", phone_ref: "cust-close", language: "hi"},
      @monday
    )

    assert {:ok, %{action: :close_politely, behaviour: "closed", state: "closed_polite"}} =
             Conversations.handle_turn("conv-close", "stop wasting my time", @monday, deps)

    assert Repo.get_by(OptOut, phone_hash: PhoneHash.hash("cust-close")) == nil
    assert [] == EvalTms.writes()
  end

  test "STOP persists a key row before the opt-out write and suppresses later shipments", %{
    deps: deps
  } do
    Conversations.open_conversation(
      %{ref: "conv-stop", phone_ref: "sup-cust", language: "en"},
      @monday
    )

    assert {:ok, %{action: :opt_out, behaviour: "write", state: "opted_out"}} =
             Conversations.handle_turn("conv-stop", "STOP", @monday, deps)

    [row] = Conversations.write_rows("conv-stop")
    assert row.action == "opt_out"

    [write] = EvalTms.writes()
    assert write.action == :opt_out
    assert write.idempotency_key == row.idempotency_key

    assert Repo.get_by(OptOut, phone_hash: PhoneHash.hash("sup-cust")) != nil

    assert {:ok, %{action: :opt_out, behaviour: "suppress", state: "opted_out"}} =
             Conversations.open_conversation(
               %{ref: "conv-stop-sibling", phone_ref: "sup-cust", language: "ta"},
               @monday
             )

    assert Conversations.message_count("conv-stop-sibling") == 0
    assert length(EvalTms.writes()) == 1
  end

  test "promise requests get a refusal and never a write", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-promise", phone_ref: "cust-promise", language: "en"},
      @monday
    )

    assert {:ok, %{action: :no_promise, behaviour: "no_write"}} =
             Conversations.handle_turn("conv-promise", "give me a refund now", @monday, deps)

    assert [] == Conversations.write_rows("conv-promise")
    assert [] == EvalTms.writes()
  end

  test "no reply sends one reminder, then escalates to the desk", %{deps: _deps} do
    Conversations.open_conversation(
      %{ref: "conv-nr", phone_ref: "cust-nr", language: "en"},
      @monday
    )

    assert {:ok, %{action: :no_reply, behaviour: nil, state: "reminded"}} =
             Conversations.advance_no_reply("conv-nr", @monday)

    assert {:ok, %{action: :no_reply, behaviour: "escalate", state: "escalated"}} =
             Conversations.advance_no_reply("conv-nr", @monday)

    {:ok, conv} = lookup("conv-nr")
    assert conv.owner == "desk"
    assert [] == EvalTms.writes()
  end

  test "desk takeover silences the bot", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-desk", phone_ref: "cust-desk", language: "en"},
      @monday
    )

    {:ok, _} = Conversations.desk_takeover("conv-desk", "operator-1")

    before_count = Conversations.message_count("conv-desk")

    assert {:error, :desk_owned} =
             Conversations.handle_turn("conv-desk", "tomorrow morning", @monday, deps)

    assert Conversations.message_count("conv-desk") == before_count
    assert [] == Conversations.write_rows("conv-desk")
    assert [] == EvalTms.writes()
  end

  test "invalid slot proposals ask again without writing", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-bad", phone_ref: "cust-bad", language: "en"},
      @monday
    )

    assert {:ok, %{behaviour: behaviour}} =
             Conversations.handle_turn("conv-bad", "sunday morning", @monday, deps)

    assert behaviour =~ "invalid_slot"

    assert {:ok, %{behaviour: behaviour}} =
             Conversations.handle_turn("conv-bad", "next monday morning", @monday, deps)

    assert behaviour =~ "invalid_slot"
    assert [] == Conversations.write_rows("conv-bad")
    assert [] == EvalTms.writes()
  end

  test "engine runs without emitting logs containing message bodies", %{deps: deps} do
    Conversations.open_conversation(
      %{ref: "conv-log", phone_ref: "cust-log", language: "en"},
      @monday
    )

    log =
      capture_log(fn ->
        Conversations.handle_turn("conv-log", "tomorrow morning", @monday, deps)
        Conversations.handle_turn("conv-log", "yes", @monday, deps)
      end)

    assert log == ""
    assert length(EvalTms.writes()) == 1
  end

  defp lookup(ref) do
    alias NdrRescue.Conversations.Conversation

    {:ok, Repo.get_by(Conversation, ref: ref)}
  end
end
