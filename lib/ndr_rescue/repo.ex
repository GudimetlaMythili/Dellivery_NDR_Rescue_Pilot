defmodule NdrRescue.Repo do
  use Ecto.Repo,
    otp_app: :ndr_rescue,
    adapter: Ecto.Adapters.Postgres
end
