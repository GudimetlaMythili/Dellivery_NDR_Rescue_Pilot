defmodule NdrRescue.Tms.Client do
  @moduledoc """
  Behaviour of the TMS client adapter. Higher layers talk to `NdrRescue.Tms`,
  which delegates to the adapter configured under
  `:ndr_rescue, :tms_adapter` (or per call via the `:adapter` option), so
  tests and future ports never need the network.
  """

  alias NdrRescue.Tms.Types

  @callback list_ndrs(Types.cursor(), keyword()) ::
              {:ok, {[Types.ndr_item()], Types.cursor()}} | {:error, Types.error()}

  @callback check_pincode(String.t(), keyword()) ::
              {:ok, :serviceable | :unserviceable} | {:error, Types.error()}

  @callback submit_reattempt(
              awb :: String.t(),
              date_ist :: String.t(),
              slot :: String.t(),
              key :: String.t(),
              keyword()
            ) ::
              {:ok, Types.ack()} | {:error, Types.error()}

  @callback submit_address(
              awb :: String.t(),
              house :: String.t(),
              landmark :: String.t() | nil,
              pincode :: String.t(),
              key :: String.t(),
              keyword()
            ) ::
              {:ok, Types.ack()} | {:error, Types.error()}

  @callback submit_payment_mode(
              awb :: String.t(),
              mode :: String.t(),
              key :: String.t(),
              keyword()
            ) ::
              {:ok, Types.ack()} | {:error, Types.error()}

  @callback submit_rto(awb :: String.t(), reason_code :: String.t(), key :: String.t(), keyword()) ::
              {:ok, Types.ack()} | {:error, Types.error()}

  @callback submit_opt_out(awb :: String.t(), key :: String.t(), keyword()) ::
              {:ok, Types.ack()} | {:error, Types.error()}
end
