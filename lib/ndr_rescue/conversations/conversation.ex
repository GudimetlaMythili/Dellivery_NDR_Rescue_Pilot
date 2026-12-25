defmodule NdrRescue.Conversations.Conversation do
  @moduledoc """
  Persisted conversation state machine row.

  `pending` holds the unconfirmed draft write (`%{"type" => ..., params}`),
  `day_offset`/`slot` and `line1`/`landmark`/`pincode` carry the collected
  proposal fields, and `ref` matches the evaluation fixture conversation id.
  Message bodies stay in the `messages` table and are never logged or printed.
  """

  use Ecto.Schema

  schema "conversations" do
    field :ref, :string
    field :phone_hash, :string
    field :language, :string
    field :state, :string, default: "pending_contact"
    field :owner, :string, default: "bot"
    field :awb, :string, default: ""
    field :pending, :map
    field :day_offset, :integer
    field :slot, :string
    field :line1, :string
    field :landmark, :string
    field :pincode, :string
    field :reminder_sent, :boolean, default: false

    timestamps()
  end

  def changeset(conv, attrs) do
    import Ecto.Changeset

    conv
    |> cast(attrs, [
      :ref,
      :phone_hash,
      :language,
      :state,
      :owner,
      :awb,
      :pending,
      :day_offset,
      :slot,
      :line1,
      :landmark,
      :pincode,
      :reminder_sent
    ])
    |> validate_required([:ref, :phone_hash, :state])
    |> unique_constraint(:ref)
  end
end
