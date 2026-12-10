defmodule GodsWheel.Sermons.SermonUpload do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "sermon_uploads" do
    field :status, :string, default: "pending"
    field :metadata, :map
    field :audio_key, :string
    field :audio_content_type, :string
    field :audio_duration, :integer
    field :audio_size, :integer
    field :thumbnail_key, :string
    field :thumbnail_content_type, :string
    field :thumbnail_size, :integer
    field :error, :map
    belongs_to :batch, GodsWheel.Sermons.SermonUploadBatch
    belongs_to :sermon, GodsWheel.Sermons.Sermon
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(upload, attrs) do
    upload
    |> cast(attrs, [
      :batch_id,
      :status,
      :metadata,
      :audio_key,
      :audio_content_type,
      :audio_size,
      :audio_duration,
      :thumbnail_key,
      :thumbnail_content_type,
      :thumbnail_size,
      :sermon_id,
      :error
    ])
    |> validate_required([
      :status,
      :metadata,
      :audio_key,
      :audio_content_type,
      :audio_size,
      :audio_duration
    ])
    |> validate_number(:audio_size, greater_than: 0)
    |> validate_number(:audio_duration, greater_than: 0)
    |> validate_number(:thumbnail_size, greater_than: 0)
    |> foreign_key_constraint(:batch_id)
    |> foreign_key_constraint(:sermon_id)
    |> unique_constraint(:audio_key)
  end
end
