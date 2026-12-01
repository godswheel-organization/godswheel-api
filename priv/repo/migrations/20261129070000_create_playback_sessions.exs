defmodule GodsWheel.Repo.Migrations.CreatePlaybackSessions do
  use Ecto.Migration

  def change do
    create table(:playback_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :session_id, :binary_id, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :sermon_id, references(:sermons, type: :binary_id, on_delete: :delete_all), null: false
      add :listened_seconds, :integer, null: false, default: 0
      add :completed_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:playback_sessions, [:session_id])
    create index(:playback_sessions, [:inserted_at])
    create index(:playback_sessions, [:user_id, :inserted_at])
    create index(:playback_sessions, [:sermon_id, :inserted_at])
  end
end
