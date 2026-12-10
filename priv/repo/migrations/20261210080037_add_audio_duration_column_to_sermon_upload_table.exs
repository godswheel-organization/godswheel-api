defmodule GodsWheel.Repo.Migrations.AddAudioDurationColumnToSermonUploadTable do
  use Ecto.Migration

  def change do
    alter table(:sermon_uploads) do
      add :audio_duration, :integer
    end
  end
end
