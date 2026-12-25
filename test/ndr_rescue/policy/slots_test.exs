defmodule NdrRescue.Policy.SlotsTest do
  use ExUnit.Case, async: true

  alias NdrRescue.Policy.Slots

  # Reference clock from docs/TEST_CASES.md: Thu 2026-01-08 10:00 IST
  @thu_1000_ist ~N[2026-01-08 10:00:00]
  @thu_2345_ist ~N[2026-01-08 23:45:00]
  @sun_1000_ist ~N[2026-01-11 10:00:00]
  # 2026-01-08 18:30 UTC == 2026-01-09 00:00 IST
  @utc_crossing_to_fri ~U[2026-01-08 18:30:00Z]

  describe "valid_slot?/3" do
    test "B1: allows today afternoon within window" do
      assert {:ok, {~D[2026-01-08], :afternoon}} =
               Slots.valid_slot?(~D[2026-01-08], :afternoon, @thu_1000_ist)
    end

    test "accepts string dates and case-insensitive slot names" do
      assert {:ok, {~D[2026-01-09], :morning}} =
               Slots.valid_slot?("2026-01-09", " Morning ", @thu_1000_ist)
    end

    test "allows +1 and +2 non-Sunday dates" do
      assert {:ok, {~D[2026-01-09], :morning}} =
               Slots.valid_slot?(~D[2026-01-09], :morning, @thu_1000_ist)

      assert {:ok, {~D[2026-01-10], :evening}} =
               Slots.valid_slot?(~D[2026-01-10], :evening, @thu_1000_ist)
    end

    test "B2: rejects Sunday inside the +3 window" do
      assert {:error, :sunday} =
               Slots.valid_slot?(~D[2026-01-11], :morning, @thu_1000_ist)
    end

    test "B3: rejects +4 days and past dates" do
      assert {:error, :out_of_window} =
               Slots.valid_slot?(~D[2026-01-12], :morning, @thu_1000_ist)

      assert {:error, :out_of_window} =
               Slots.valid_slot?(~D[2026-01-07], :evening, @thu_1000_ist)
    end

    test "B7: when now is Sunday, today is rejected and Mon..Wed are allowed" do
      assert {:error, :sunday} =
               Slots.valid_slot?(~D[2026-01-11], :afternoon, @sun_1000_ist)

      assert {:ok, {~D[2026-01-12], :morning}} =
               Slots.valid_slot?(~D[2026-01-12], :morning, @sun_1000_ist)

      assert {:ok, {~D[2026-01-14], :evening}} =
               Slots.valid_slot?(~D[2026-01-14], :evening, @sun_1000_ist)

      assert {:error, :out_of_window} =
               Slots.valid_slot?(~D[2026-01-15], :morning, @sun_1000_ist)
    end

    test "B8: converts UTC timestamp to IST before checking today..+3" do
      assert ~D[2026-01-09] = Slots.to_ist_date(@utc_crossing_to_fri)

      assert {:error, :out_of_window} =
               Slots.valid_slot?(~D[2026-01-08], :evening, @utc_crossing_to_fri)

      assert {:ok, {~D[2026-01-09], :afternoon}} =
               Slots.valid_slot?(~D[2026-01-09], :afternoon, @utc_crossing_to_fri)

      assert {:error, :sunday} =
               Slots.valid_slot?(~D[2026-01-11], :morning, @utc_crossing_to_fri)

      assert {:ok, {~D[2026-01-12], :morning}} =
               Slots.valid_slot?(~D[2026-01-12], :morning, @utc_crossing_to_fri)
    end

    test "B9: rejects elapsed same-day slot windows in IST" do
      assert {:error, :out_of_window} =
               Slots.valid_slot?(~D[2026-01-08], :morning, @thu_2345_ist)

      assert {:error, :out_of_window} =
               Slots.valid_slot?(~D[2026-01-08], :evening, @thu_2345_ist)

      assert {:ok, {~D[2026-01-09], :morning}} =
               Slots.valid_slot?(~D[2026-01-09], :morning, @thu_2345_ist)
    end

    test "rejects invalid slots and malformed dates" do
      assert {:error, :invalid_slot} =
               Slots.valid_slot?(~D[2026-01-09], :midnight, @thu_1000_ist)

      assert {:error, :invalid_slot} =
               Slots.valid_slot?(~D[2026-01-09], "10am-12pm", @thu_1000_ist)

      assert {:error, :invalid_slot} =
               Slots.valid_slot?("not-a-date", :morning, @thu_1000_ist)
    end

    test "accepts Date-only now without failing on elapsed check" do
      assert {:ok, {~D[2026-01-08], :morning}} =
               Slots.valid_slot?(~D[2026-01-08], :morning, ~D[2026-01-08])
    end

    test "handles DateTime with non-UTC offset" do
      {:ok, dt, _} = DateTime.from_iso8601("2026-01-09T00:30:00+05:30")

      assert {:ok, {~D[2026-01-09], :morning}} =
               Slots.valid_slot?(~D[2026-01-09], :morning, dt)

      assert {:error, :out_of_window} =
               Slots.valid_slot?(~D[2026-01-08], :evening, dt)
    end
  end

  describe "available_slots/1" do
    test "omits Sunday and elapsed same-day windows" do
      available = Slots.available_slots(@thu_2345_ist)

      assert Enum.map(available, & &1.date) == [~D[2026-01-09], ~D[2026-01-10]]
      assert Enum.all?(available, &(&1.slots == [:morning, :afternoon, :evening]))
    end

    test "B11: skips Sunday when now is Saturday and keeps Mon..Tue" do
      sat_1200_ist = ~N[2026-01-10 12:00:00]
      available = Slots.available_slots(sat_1200_ist)

      assert Enum.map(available, & &1.date) == [
               ~D[2026-01-10],
               ~D[2026-01-12],
               ~D[2026-01-13]
             ]

      assert hd(available).slots == [:afternoon, :evening]
    end
  end
end
