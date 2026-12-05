defmodule GodsWheel.Sermons.Sermon do
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query, only: [from: 2]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "sermons" do
    field :title, :string
    field :slug, :string
    field :description, :string
    field :audio_url, :string
    field :thumbnail_url, :string
    field :duration_seconds, :integer
    field :language, :string
    field :source, :string
    field :sermon_upload_id, :binary_id
    field :published_at, :utc_datetime_usec

    belongs_to :speaker, GodsWheel.Sermons.Speaker

    many_to_many :categories, GodsWheel.Sermons.Category,
      join_through: "sermon_categories",
      on_replace: :delete

    many_to_many :scriptures, GodsWheel.Sermons.Scripture,
      join_through: "sermon_scriptures",
      on_replace: :delete

    timestamps(type: :utc_datetime_usec)
  end


  @doc """
  Restricts a sermon query to sermons whose publication time has arrived.

  Use this scope for every listener-facing sermon query.
  """
  def published(query \\ __MODULE__) do
    now = DateTime.utc_now()

    from sermon in query,
      where: not is_nil(sermon.published_at) and sermon.published_at <= ^now
  end

  def changeset(sermon, attrs) do
    sermon
    |> cast(attrs, [
      :title,
      :slug,
      :description,
      :audio_url,
      :thumbnail_url,
      :duration_seconds,
      :language,
      :source,
      :sermon_upload_id,
      :source,
      :sermon_upload_id,
      :speaker_id,
      :published_at
    ])
    |> update_change(:title, &String.trim/1)
    |> update_change(:slug, &(&1 |> String.trim() |> String.downcase()))
    |> validate_required([:title, :slug, :audio_url, :speaker_id])
    |> validate_length(:title, max: 200)
    |> validate_length(:slug, max: 220)
    |> validate_number(:duration_seconds, greater_than: 0)
    |> foreign_key_constraint(:speaker_id)
    |> unique_constraint(:slug)
  end
end
