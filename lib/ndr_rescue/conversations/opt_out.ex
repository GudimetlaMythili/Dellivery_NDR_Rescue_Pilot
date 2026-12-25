defmodule NdrRescue.Conversations.OptOut do
  @moduledoc """
  Customer-level STOP suppression keyed by the HMAC phone hash, so one STOP
  silences every current and future shipment for that customer.
  """

  use Ecto.Schema

  schema "opt_outs" do
    field :phone_hash, :string
    field :source_ref, :string, default: ""

    timestamps()
  end

  def changeset(opt_out, attrs) do
    import Ecto.Changeset

    opt_out
    |> cast(attrs, [:phone_hash, :source_ref])
    |> validate_required([:phone_hash])
    |> unique_constraint(:phone_hash)
  end
end
