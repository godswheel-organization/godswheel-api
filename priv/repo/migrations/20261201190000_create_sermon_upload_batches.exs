defmodule GodsWheel.Repo.Migrations.CreateSermonUploadBatches do
  use Ecto.Migration

  def change do
    create table(:sermon_upload_batches, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :status, :string, null: false, default: "pending"
      add :total_count, :integer, null: false
      add :completed_count, :integer, null: false, default: 0
      add :failed_count, :integer, null: false, default: 0
      timestamps(type: :utc_datetime_usec)
    end

    create table(:sermon_uploads, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :batch_id, references(:sermon_upload_batches, type: :binary_id, on_delete: :delete_all),
        null: false

      add :status, :string, null: false, default: "pending"
      add :metadata, :map, null: false
      add :audio_key, :string, null: false
      add :audio_content_type, :string, null: false
      add :audio_size, :bigint, null: false
      add :thumbnail_key, :string
      add :thumbnail_content_type, :string
      add :thumbnail_size, :bigint
      add :sermon_id, references(:sermons, type: :binary_id, on_delete: :nilify_all)
      add :error, :map
      timestamps(type: :utc_datetime_usec)
    end

    create index(:sermon_uploads, [:batch_id, :status])
    create index(:sermon_uploads, [:status, :updated_at])
    create unique_index(:sermon_uploads, [:audio_key])

    alter table(:sermons) do
      add :source, :string
      add :sermon_upload_id, references(:sermon_uploads, type: :binary_id, on_delete: :restrict)
    end

    create unique_index(:sermons, [:sermon_upload_id])
  end
end
