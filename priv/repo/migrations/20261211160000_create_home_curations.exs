defmodule GodsWheel.Repo.Migrations.CreateHomeCurations do
  use Ecto.Migration

  def change do
    create table(:home_curations, primary_key: false) do
      add :key, :string, primary_key: true, default: "default"
      add :draft_config, :map, null: false
      add :published_config, :map, null: false
      add :published_at, :utc_datetime_usec

      add :published_by_id,
          references(:users, type: :binary_id, on_delete: :nilify_all)

      add :lock_version, :integer, null: false, default: 1

      timestamps(type: :utc_datetime_usec)
    end
  end
end
