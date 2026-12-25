defmodule NdrRescue.Policy.PincodeTest do
  use ExUnit.Case, async: true

  alias NdrRescue.Policy.Pincode

  # Synthetic non-personal 6-digit test shapes (first digit 1-8).
  @valid_pin "500000"

  describe "valid_format?/1 and validate/1" do
    test "accepts valid 6-digit ASCII pincode starting 1-8" do
      assert Pincode.valid_format?(@valid_pin)
      assert {:ok, @valid_pin} = Pincode.validate("  #{@valid_pin}  ")
    end

    test "C5: rejects malformed pincode shapes" do
      for bad <- ["50000", "5000000", "012345", "900000", "50A000", "abc"] do
        refute Pincode.valid_format?(bad)
        assert {:error, :invalid_pincode} = Pincode.validate(bad)
      end

      assert {:error, :missing_pincode} = Pincode.validate("")
      assert {:error, :missing_pincode} = Pincode.validate("   ")
      assert {:error, :missing_pincode} = Pincode.validate(nil)
    end
  end

  describe "check/2" do
    test "validates format first without invoking checker on malformed pincode" do
      called? = fn _ -> flunk("checker must not be called for invalid format") end
      assert {:error, :invalid_pincode} = Pincode.check("01234", called?)
    end

    test "C6: passes through serviceable and unserviceable results" do
      assert {:ok, :serviceable} =
               Pincode.check(@valid_pin, fn @valid_pin -> {:ok, :serviceable} end)

      assert {:ok, :unserviceable} =
               Pincode.check(@valid_pin, fn @valid_pin -> {:ok, :unserviceable} end)
    end
  end

  describe "validate_address_fields/1" do
    test "accepts complete valid address with atom or string keys" do
      assert {:ok,
              %{
                house: "Flat 1",
                landmark: "Clock Gate",
                pincode: @valid_pin,
                line1: "Flat 1, Test Lane"
              }} =
               Pincode.validate_address_fields(%{
                 house: "  Flat 1 ",
                 landmark: " Clock Gate ",
                 pincode: " #{@valid_pin} ",
                 line1: " Flat 1, Test Lane "
               })

      assert {:ok, %{house: "Unit 2"}} =
               Pincode.validate_address_fields(%{
                 "house_number" => "Unit 2",
                 "landmark" => "Park",
                 "pincode" => @valid_pin,
                 "line1" => "Unit 2, Lane"
               })
    end

    test "checks pincode first and requires house, landmark, and line1 >= 5 chars" do
      assert {:error, [:invalid_pincode, :missing_house, :missing_landmark, :line1_too_short]} =
               Pincode.validate_address_fields(%{
                 pincode: "01234",
                 house: "",
                 landmark: "   ",
                 line1: "1234"
               })
    end

    test "returns missing errors when fields are omitted" do
      assert {:error, [:missing_pincode, :missing_house, :missing_landmark, :missing_line1]} =
               Pincode.validate_address_fields(%{})
    end

    test "accepts line1 with exact length 5 and rejects length 4" do
      base = %{house: "1", landmark: "Gate", pincode: @valid_pin}
      assert {:ok, %{line1: "12345"}} = Pincode.validate_address_fields(Map.put(base, :line1, "12345"))

      assert {:error, [:line1_too_short]} =
               Pincode.validate_address_fields(Map.put(base, :line1, " 1234 "))
    end

    test "rejects whitespace-only line1 as missing" do
      base = %{house: "1", landmark: "Gate", pincode: @valid_pin}

      assert {:error, [:missing_line1]} =
               Pincode.validate_address_fields(Map.put(base, :line1, "     "))
    end
  end
end
