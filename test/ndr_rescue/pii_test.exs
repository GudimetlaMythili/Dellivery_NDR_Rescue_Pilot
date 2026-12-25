defmodule NdrRescue.PiiTest do
  use ExUnit.Case, async: true

  alias NdrRescue.Pii

  # Obviously synthetic repeated/placeholder patterns only — no real PII.
  @fake_phone "9000000000"
  @fake_phone_intl "+91 90000-00000"
  @fake_pin "500000"

  describe "hash_phone/2" do
    test "produces identical HMAC hash for equivalent formatted numbers" do
      assert {:ok, h1} = Pii.hash_phone(@fake_phone, "test-pepper")
      assert {:ok, h2} = Pii.hash_phone(@fake_phone_intl, "test-pepper")
      assert h1 == h2
      assert byte_size(h1) == 64
      refute h1 =~ @fake_phone
    end

    test "differs with different peppers and rejects invalid inputs" do
      assert {:ok, h1} = Pii.hash_phone(@fake_phone, "pepper-1")
      assert {:ok, h2} = Pii.hash_phone(@fake_phone, "pepper-2")
      refute h1 == h2

      assert {:error, :invalid_pepper} = Pii.hash_phone(@fake_phone, "")
      assert {:error, :invalid_phone} = Pii.hash_phone("12345", "pepper-1")
    end
  end

  describe "redact/1" do
    test "E1: redacts phone numbers and addresses in English" do
      text =
        "My name is TestUser, my phone is #{@fake_phone_intl}, deliver to Flat 1, Test Lane, near Test Gate, #{@fake_pin}"

      redacted = Pii.redact(text)

      refute redacted =~ "90000"
      refute redacted =~ @fake_pin
      refute redacted =~ "Test Lane"
      refute redacted =~ "TestUser"
      assert redacted =~ "<REDACTED_NAME>"
      assert redacted =~ "<REDACTED_PHONE>"
      assert redacted =~ "<REDACTED_ADDRESS>"
      assert Pii.safe_for_ai?(redacted)
    end

    test "E2-E4: redacts PII in Hindi, Hinglish, and Tamil" do
      samples = [
        "मेरा नाम TestUser है, फ़ोन #{@fake_phone}, पता Flat 1, Test Lane, पिनकोड #{@fake_pin}",
        "naam TestUser, phone #{@fake_phone}, ghar Flat 1, near Test Gate, pin #{@fake_pin}",
        "பெயர் TestUser, தொலைபேசி #{@fake_phone}, முகவரி Flat 1, Test Lane, அஞ்சல் குறியீடு #{@fake_pin}"
      ]

      for sample <- samples do
        redacted = Pii.redact(sample)
        refute redacted =~ @fake_phone
        refute redacted =~ @fake_pin
        refute redacted =~ "TestUser"
        assert redacted =~ "<REDACTED_PHONE>"
        assert redacted =~ "<REDACTED_ADDRESS>"
        assert Pii.safe_for_ai?(redacted)
      end
    end

    test "leaves safe messages untouched and detects unredacted phone or pincode" do
      safe = "Please choose Friday afternoon."
      assert Pii.redact(safe) == safe
      assert Pii.safe_for_ai?(safe)

      refute Pii.safe_for_ai?("call #{@fake_phone}")
      refute Pii.safe_for_ai?("pin #{@fake_pin}")
    end

    test "does not falsely redact Hindi words merely containing पता as a suffix" do
      safe = "ऑर्डर लापता है"
      assert Pii.redact(safe) == safe
    end
  end

  describe "redact_map/1" do
    test "redacts sensitive keys recursively without touching safe metadata" do
      input = %{
        shipment_id: "S1",
        phone: @fake_phone,
        address: %{line1: "Flat 1, Test Lane", pincode: @fake_pin},
        authorization: "Bearer secret-token",
        note: "Call on #{@fake_phone}"
      }

      result = Pii.redact_map(input)

      assert result.shipment_id == "S1"
      assert result.phone == "<REDACTED_PHONE>"
      assert result.address == "<REDACTED_ADDRESS>"
      assert result.authorization == "<REDACTED_SECRET>"
      assert result.note == "Call on <REDACTED_PHONE>"
    end
  end
end
