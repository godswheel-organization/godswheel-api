defmodule GodsWheel.Repo.Migrations.CreateSermonReports do
  use Ecto.Migration

  def change do
    create table(:sermon_reports, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :sermon_id, references(:sermons, type: :binary_id, on_delete: :restrict), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :restrict), null: false
      add :description, :text, null: false
      add :status, :string, null: false, default: "pending"
      add :deleted_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:sermon_reports, [:sermon_id, :user_id])
    create index(:sermon_reports, [:status, :inserted_at])
    create index(:sermon_reports, [:sermon_id])
    create index(:sermon_reports, [:user_id])
    create index(:sermon_reports, [:deleted_at])
  end
end
