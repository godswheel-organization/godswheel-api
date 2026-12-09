defmodule GodsWheel.Repo.Migrations.AllowStandaloneSermonUploads do
  use Ecto.Migration

  def change do
    alter table(:sermon_uploads) do
      modify :batch_id, :binary_id, null: true
    end
  end
end
