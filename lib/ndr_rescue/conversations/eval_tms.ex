defmodule NdrRescue.Conversations.EvalTms do
  @moduledoc """
  In-process TMS stub used by `mix ndr.eval` and the conversation tests.

  Implements `NdrRescue.Tms.Client`: records every write attempt (action, awb,
  params, idempotency key) and answers pincode serviceability from a
  configurable set. Never performs HTTP and never stores message bodies, names
  or phones.
  """

  @behaviour NdrRescue.Tms.Client

  @name __MODULE__.Agent

  def start(opts \\ []) do
    serviceable = opts |> Keyword.get(:serviceable, []) |> MapSet.new()

    case Agent.start_link(fn -> %{serviceable: serviceable, writes: [], pin_checks: []} end,
           name: @name
         ) do
      {:ok, pid} ->
        {:ok, pid}

      {:error, {:already_started, pid}} ->
        reset(serviceable)
        {:ok, pid}
    end
  end

  def reset(serviceable \\ MapSet.new()) do
    Agent.update(@name, fn _ ->
      %{serviceable: MapSet.new(serviceable), writes: [], pin_checks: []}
    end)
  end

  @doc "Recorded writes in call order; contains only action fields and keys."
  @spec writes() :: [map()]
  def writes, do: Agent.get(@name, fn state -> state.writes end)

  @doc "Pincode serviceability lookups performed, in order."
  @spec pin_checks() :: [String.t()]
  def pin_checks, do: Agent.get(@name, fn state -> state.pin_checks end)

  @impl true
  def list_ndrs(_cursor, _opts), do: {:ok, {[], nil}}

  @impl true
  def check_pincode(pincode, _opts) do
    record(:pin_checks, pincode)

    if Agent.get(@name, fn state -> MapSet.member?(state.serviceable, pincode) end) do
      {:ok, :serviceable}
    else
      {:ok, :unserviceable}
    end
  end

  @impl true
  def submit_reattempt(awb, date_ist, slot, key, _opts) do
    record_write(:reattempt, awb, %{date: date_ist, slot: slot}, key)
  end

  @impl true
  def submit_address(awb, house, landmark, pincode, key, _opts) do
    record_write(:address, awb, %{line1: house, landmark: landmark, pincode: pincode}, key)
  end

  @impl true
  def submit_payment_mode(awb, mode, key, _opts) do
    record_write(:payment_mode, awb, %{mode: mode}, key)
  end

  @impl true
  def submit_rto(awb, reason_code, key, _opts) do
    record_write(:rto, awb, %{reason: reason_code}, key)
  end

  @impl true
  def submit_opt_out(awb, key, _opts) do
    record_write(:opt_out, awb, %{}, key)
  end

  defp record_write(action, awb, params, key) do
    entry = %{action: action, awb: awb, params: params, idempotency_key: key}
    Agent.update(@name, fn state -> %{state | writes: state.writes ++ [entry]} end)
    {:ok, %{replayed: false}}
  end

  defp record(:pin_checks, value) do
    Agent.update(@name, fn state -> %{state | pin_checks: state.pin_checks ++ [value]} end)
  end
end
