defmodule NdrRescue.TmsTest do
  @moduledoc "Facade concerns: adapter injection and Idempotency-Key hygiene."

  use ExUnit.Case, async: true

  alias NdrRescue.Tms

  defmodule StubAdapter do
    @behaviour NdrRescue.Tms.Client

    @impl true
    def list_ndrs(cursor, _opts), do: {:ok, {[:page], cursor}}

    @impl true
    def check_pincode(_pincode, _opts), do: {:ok, :serviceable}

    @impl true
    def submit_reattempt(_awb, _date, _slot, _key, _opts), do: {:ok, %{replayed: false}}

    @impl true
    def submit_address(_awb, _house, _landmark, _pincode, _key, _opts),
      do: {:ok, %{replayed: false}}

    @impl true
    def submit_payment_mode(_awb, _mode, _key, _opts), do: {:ok, %{replayed: false}}

    @impl true
    def submit_rto(_awb, _reason, _key, _opts), do: {:ok, %{replayed: false}}

    @impl true
    def submit_opt_out(_awb, _key, _opts), do: {:ok, %{replayed: false}}
  end

  test "delegates to the adapter injected per call, keeping the cursor" do
    assert {:ok, {[:page], 7}} = Tms.list_ndrs(7, adapter: StubAdapter)
    assert {:ok, :serviceable} = Tms.check_pincode("560001", adapter: StubAdapter)
    assert {:ok, %{replayed: false}} = Tms.submit_opt_out("AWB", "k", adapter: StubAdapter)
  end

  test "new_idempotency_key minted keys are random, opaque and PII-free" do
    keys = for _ <- 1..200, do: Tms.new_idempotency_key()

    assert length(Enum.uniq(keys)) == 200

    for key <- keys do
      assert String.starts_with?(key, "ndr_")
      assert byte_size(key) >= 24
      assert key =~ ~r/^ndr_[A-Za-z0-9_-]+$/
    end
  end

  test "keys carry no customer-identifiable pattern (no phones, awbs or pincodes)" do
    samples = for _ <- 1..50, do: Tms.new_idempotency_key()
    joined = Enum.join(samples, " ")

    refute joined =~ ~r/\d{6}/
    refute joined =~ ~r/\d{10}/
    refute joined =~ "AWB"
  end
end
