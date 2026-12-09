defmodule GodsWheel.Sermons.PlaybackSession do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "playback_sessions" do
    field :session_id, Ecto.UUID
    field :listened_seconds, :integer, default: 0
    field :listened_segments, :map, default: %{"intervals" => []}
    field :completed_at, :utc_datetime_usec

    belongs_to :user, GodsWheel.Accounts.User
    belongs_to :sermon, GodsWheel.Sermons.Sermon

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(session, attrs) do
    session
    |> cast(attrs, [
      :session_id,
      :user_id,
      :sermon_id,
      :listened_seconds,
      :listened_segments,
      :completed_at
    ])
    |> validate_required([:session_id, :user_id, :sermon_id, :listened_seconds])
    |> validate_number(:listened_seconds, greater_than_or_equal_to: 0)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:sermon_id)
    |> unique_constraint(:session_id)
  end
end
