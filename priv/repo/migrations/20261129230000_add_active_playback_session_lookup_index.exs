defmodule GodsWheel.Repo.Migrations.AddActivePlaybackSessionLookupIndex do
  use Ecto.Migration

  def change do
    create index(
             :playback_sessions,
             [:user_id, :sermon_id],
             where: "completed_at IS NULL",
             name: :playback_sessions_active_user_sermon_index
           )
  end
end
