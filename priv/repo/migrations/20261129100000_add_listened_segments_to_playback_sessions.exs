defmodule GodsWheel.Repo.Migrations.AddListenedSegmentsToPlaybackSessions do
  use Ecto.Migration

  def change do
    alter table(:playback_sessions) do
      add :listened_segments, :map, null: false, default: %{intervals: []}
    end
  end
end
