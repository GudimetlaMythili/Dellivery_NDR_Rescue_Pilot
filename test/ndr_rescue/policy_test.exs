defmodule NdrRescue.PolicyTest do
  use ExUnit.Case, async: true

  alias NdrRescue.Policy

  describe "opening_lang/1" do
    test "returns known languages and falls back to :bilingual" do
      assert Policy.opening_lang(:en) == :en
      assert Policy.opening_lang("hi") == :hi
      assert Policy.opening_lang(" Hinglish ") == :hinglish
      assert Policy.opening_lang("tamil") == :ta
      assert Policy.opening_lang(nil) == :bilingual
      assert Policy.opening_lang("") == :bilingual
      assert Policy.opening_lang("unknown") == :bilingual
    end
  end

  describe "facade delegates" do
    test "exposes core policy contracts" do
      assert {:ok, {~D[2026-01-09], :morning}} =
               Policy.valid_slot?(~D[2026-01-09], :morning, ~N[2026-01-08 10:00:00])

      assert {:ok, :close_polite} = Policy.classify_message("Stop wasting my time")
      assert {:ok, :stop} = Policy.classify_message("STOP")
      assert Policy.valid_pincode?("500000")

      assert {:ok, %{pincode: "500000"}} =
               Policy.validate_address_fields(%{
                 house: "1",
                 landmark: "Gate",
                 pincode: "500000",
                 line1: "1, Test Lane"
               })

      assert {:error, :not_confirmed} =
               Policy.authorize_write(%{state: :awaiting_confirmation, owner: :bot}, :reattempt)

      assert {:error, :forbidden_promise} =
               Policy.guard_reply("We will refund you.")
    end
  end
end
