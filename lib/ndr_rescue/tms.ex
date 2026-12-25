defmodule NdrRescue.Tms do
  @moduledoc """
  Facade for all TMS traffic: NDR listing with pagination, pincode
  serviceability checks, and the five writes (reattempt, address,
  payment-mode, rto, opt-out).

  Every write takes an `idempotency_key` supplied by the caller. Keys are
  minted with `new_idempotency_key/0` (random per confirmed action) and never
  derived from payload content or customer data. Retries inside this client
  reuse the exact same key.

  Delegates to the adapter under `:ndr_rescue, :tms_adapter`
  (default `NdrRescue.Tms.Http`); tests can inject another adapter through the
  per-call `:adapter` option. Returned NDR items and acknowledgements contain
  customer PII: treat them as data, never log or forward them.
  """

  alias NdrRescue.Tms.Http

  @default_adapter Http

  @doc """
  Random, opaque Idempotency-Key for one confirmed write action.
  Contains no PII, no key material and no payload-derived material.
  """
  @spec new_idempotency_key() :: String.t()
  def new_idempotency_key do
    "ndr_" <> Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
  end

  @doc """
  Lists one page of NDRs. `cursor` is the page number carried forward from a
  previous result's next cursor; `nil` starts at the first page. Returns
  `{:ok, {items, next_cursor}}` where `next_cursor` is `nil` at the end.
  """
  @spec list_ndrs(NdrRescue.Tms.Types.cursor(), keyword()) ::
          {:ok, {[NdrRescue.Tms.Types.ndr_item()], NdrRescue.Tms.Types.cursor()}}
          | {:error, NdrRescue.Tms.Types.error()}
  def list_ndrs(cursor \\ nil, opts \\ []) do
    adapter(opts).list_ndrs(cursor, opts)
  end

  @doc "Checks serviceability of a pincode: `:serviceable` or `:unserviceable`."
  @spec check_pincode(String.t(), keyword()) ::
          {:ok, :serviceable | :unserviceable} | {:error, NdrRescue.Tms.Types.error()}
  def check_pincode(pincode, opts \\ []) do
    adapter(opts).check_pincode(pincode, opts)
  end

  @doc "Submits a re-attempt slot (`date` is an ISO date string, IST)."
  @spec submit_reattempt(String.t(), String.t(), String.t(), String.t(), keyword()) ::
          {:ok, NdrRescue.Tms.Types.ack()} | {:error, NdrRescue.Tms.Types.error()}
  def submit_reattempt(awb, date_ist, slot, idempotency_key, opts \\ []) do
    adapter(opts).submit_reattempt(awb, date_ist, slot, idempotency_key, opts)
  end

  @doc "Submits a corrected address (house line, optional landmark, pincode)."
  @spec submit_address(
          String.t(),
          String.t(),
          String.t() | nil,
          String.t(),
          String.t(),
          keyword()
        ) ::
          {:ok, NdrRescue.Tms.Types.ack()} | {:error, NdrRescue.Tms.Types.error()}
  def submit_address(awb, house, landmark, pincode, idempotency_key, opts \\ []) do
    adapter(opts).submit_address(awb, house, landmark, pincode, idempotency_key, opts)
  end

  @doc "Submits a payment-mode change (`\"prepaid\"`)."
  @spec submit_payment_mode(String.t(), String.t(), String.t(), keyword()) ::
          {:ok, NdrRescue.Tms.Types.ack()} | {:error, NdrRescue.Tms.Types.error()}
  def submit_payment_mode(awb, mode, idempotency_key, opts \\ []) do
    adapter(opts).submit_payment_mode(awb, mode, idempotency_key, opts)
  end

  @doc "Submits a return-to-origin request with a reason code."
  @spec submit_rto(String.t(), String.t(), String.t(), keyword()) ::
          {:ok, NdrRescue.Tms.Types.ack()} | {:error, NdrRescue.Tms.Types.error()}
  def submit_rto(awb, reason_code, idempotency_key, opts \\ []) do
    adapter(opts).submit_rto(awb, reason_code, idempotency_key, opts)
  end

  @doc "Submits the customer opt-out for the shipment."
  @spec submit_opt_out(String.t(), String.t(), keyword()) ::
          {:ok, NdrRescue.Tms.Types.ack()} | {:error, NdrRescue.Tms.Types.error()}
  def submit_opt_out(awb, idempotency_key, opts \\ []) do
    adapter(opts).submit_opt_out(awb, idempotency_key, opts)
  end

  defp adapter(opts) do
    Keyword.get(opts, :adapter) ||
      Application.get_env(:ndr_rescue, :tms_adapter, @default_adapter)
  end
end
