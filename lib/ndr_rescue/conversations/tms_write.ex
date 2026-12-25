defmodule NdrRescue.Conversations.TmsWrite do
  @moduledoc """
  Persisted TMS write intent.

  The random `idempotency_key` is generated and this row is inserted with
  status `queued` BEFORE any HTTP attempt, so a crash mid-write can resume
  with the same key. Params carry only action fields (date/slot/address/pin),
  never names, phones or free-form customer text.
  """

  use Ecto.Schema

  schema "tms_writes" do
    field :conversation_id, :id
    field :action, :string
    field :params, :map
    field :idempotency_key, :string
    field :status, :string, default: "queued"

    timestamps()
  end

  def changeset(write, attrs) do
    import Ecto.Changeset

    write
    |> cast(attrs, [:conversation_id, :action, :params, :idempotency_key, :status])
    |> validate_required([:conversation_id, :action, :idempotency_key])
    |> unique_constraint(:idempotency_key)
  end
end
