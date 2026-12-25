defmodule NdrRescue.Tms.Types do
  @moduledoc """
  Shared types for the TMS client.

  Values crossing this boundary may contain customer PII (NDR list items,
  write acknowledgements). They are data only: never log, inspect or forward
  them to third-party services.
  """

  @type ndr_item :: map()

  @type cursor :: pos_integer() | nil

  @type ack ::
          %{
            awb: String.t() | nil,
            status: String.t() | nil,
            next_attempt: map() | nil,
            payment_link: String.t() | nil,
            payment_mode: String.t() | nil,
            opted_out: boolean() | nil,
            address: map() | nil,
            replayed: boolean()
          }

  @type error ::
          :auth
          | :invalid_pincode
          | :timeout
          | {:rate_limited, non_neg_integer()}
          | {:transient, status :: pos_integer()}
          | {:network_error, term()}
          | {:client_error, status :: pos_integer(), code :: String.t() | nil}
          | :unknown
end
