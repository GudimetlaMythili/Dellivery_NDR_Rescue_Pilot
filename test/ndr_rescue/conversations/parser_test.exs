defmodule NdrRescue.Conversations.ParserTest do
  @moduledoc "Deterministic slot/address extraction on a fixed Monday IST clock."

  use ExUnit.Case, async: true

  alias NdrRescue.Conversations.Parser

  # Monday, 2025-12-22, 10:00 IST.
  @monday ~U[2025-12-22T04:30:00Z]

  test "parses relative dates across languages into day offsets" do
    assert {:ok, %{day_offset: 0, slot: :afternoon}} =
             Parser.parse_slot_proposal("today afternoon", @monday)

    assert {:ok, %{day_offset: 1, slot: :morning}} =
             Parser.parse_slot_proposal("tomorrow morning", @monday)

    assert {:ok, %{day_offset: 1, slot: :evening}} =
             Parser.parse_slot_proposal("kal shaam bhej do", @monday)

    assert {:ok, %{day_offset: 1, slot: :morning}} = Parser.parse_slot_proposal("कल सुबह", @monday)
    assert {:ok, %{day_offset: 1, slot: :morning}} = Parser.parse_slot_proposal("நாளை காலை", @monday)

    assert {:ok, %{day_offset: 2, slot: :evening}} =
             Parser.parse_slot_proposal("day after tomorrow evening", @monday)

    assert {:ok, %{day_offset: 2, slot: :evening}} =
             Parser.parse_slot_proposal("parso shaam", @monday)
  end

  test "maps clock times to slot windows" do
    assert {:ok, %{day_offset: 1, slot: :morning}} =
             Parser.parse_slot_proposal("tomorrow 11am", @monday)

    assert {:ok, %{day_offset: 1, slot: :afternoon}} =
             Parser.parse_slot_proposal("tomorrow 2pm", @monday)

    assert {:ok, %{day_offset: 1, slot: :evening}} =
             Parser.parse_slot_proposal("tomorrow 6pm", @monday)
  end

  test "weekday names resolve inside the window; Sunday and +4 are rejected" do
    assert {:ok, %{day_offset: 2, slot: :morning}} =
             Parser.parse_slot_proposal("wednesday morning", @monday)

    assert {:error, :sunday} = Parser.parse_slot_proposal("sunday morning", @monday)
    assert {:error, :out_of_window} = Parser.parse_slot_proposal("next monday morning", @monday)
  end

  test "missing slot or missing date are reported, never guessed" do
    assert {:error, :missing_slot} = Parser.parse_slot_proposal("tomorrow", @monday)
    assert {:error, :missing_date} = Parser.parse_slot_proposal("just the morning", @monday)
  end

  test "address parsing extracts pincode first, then line1 and landmark" do
    assert {:ok, %{line1: "Flat 7C Green Gate", landmark: "near bakery", pincode: "560095"}} =
             Parser.parse_address(
               "New address Flat 7C Green Gate landmark near bakery pincode 560095"
             )

    assert {:error, :missing_pincode} =
             Parser.parse_address("New address Flat 7C Green Gate only")

    assert {:error, :invalid_pincode} =
             Parser.parse_address("New address Flat 7C Green Gate pincode 099999")

    assert {:ok, %{line1: "Flat 7C Green Gate", landmark: "near bakery", pincode: "560095"}} =
             Parser.parse_address("pincode 560095 only",
               previous_line1: "Flat 7C Green Gate",
               previous_landmark: "near bakery"
             )
  end

  test "promise requests are detected for the no-promise path" do
    assert Parser.promise_request?("give me a refund now")
    assert Parser.promise_request?("any discount on this order?")
    assert Parser.promise_request?("क्या रिफंड मिलेगा?")
    assert Parser.promise_request?("இலவச டெலிவரி வேண்டும்")
    refute Parser.promise_request?("tomorrow morning please")
  end
end
