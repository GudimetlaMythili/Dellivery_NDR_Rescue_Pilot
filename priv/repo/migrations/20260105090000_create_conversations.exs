defmodule NdrRescue.Repo.Migrations.CreateConversations do
  use Ecto.Migration

  def change do
    create table(:conversations) do
      add :ref, :string, null: false
      add :phone_hash, :string, null: false
      add :language, :string
      add :state, :string, null: false, default: "pending_contact"
      add :owner, :string, null: false, default: "bot"
      add :awb, :string, null: false, default: ""
      add :pending, :map
      add :day_offset, :integer
      add :slot, :string
      add :line1, :string
      add :landmark, :string
      add :pincode, :string
      add :reminder_sent, :boolean, null: false, default: false

      timestamps()
    end

    create unique_index(:conversations, [:ref])
    create index(:conversations, [:phone_hash])

    create table(:messages) do
      add :conversation_id, references(:conversations, on_delete: :delete_all), null: false
      add :direction, :string, null: false
      add :sender, :string, null: false
      add :language, :string, null: false, default: ""
      add :body, :text, null: false

      timestamps()
    end

    create index(:messages, [:conversation_id])

    create table(:tms_writes) do
      add :conversation_id, references(:conversations, on_delete: :delete_all), null: false
      add :action, :string, null: false
      add :params, :map
      add :idempotency_key, :string, null: false
      add :status, :string, null: false, default: "queued"

      timestamps()
    end

    create unique_index(:tms_writes, [:idempotency_key])
    create index(:tms_writes, [:conversation_id])

    create table(:opt_outs) do
      add :phone_hash, :string, null: false
      add :source_ref, :string, null: false, default: ""

      timestamps()
    end

    create unique_index(:opt_outs, [:phone_hash])
  end
end
