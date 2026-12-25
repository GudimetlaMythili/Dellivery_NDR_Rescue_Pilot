defmodule NdrRescue.Conversations.Message do
  @moduledoc """
  One inbound or outbound chat row. `body` is customer conversation content:
  treat as PII — never log, print or send outside the app.
  """

  use Ecto.Schema

  schema "messages" do
    field :conversation_id, :id
    field :direction, :string
    field :sender, :string
    field :language, :string, default: ""
    field :body, :string

    timestamps()
  end

  def changeset(msg, attrs) do
    import Ecto.Changeset

    msg
    |> cast(attrs, [:conversation_id, :direction, :sender, :language, :body])
    |> validate_required([:conversation_id, :direction, :sender, :body])
  end
end
