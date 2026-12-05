defmodule GodsWheel.Sermons.SermonUploadBatch do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "sermon_upload_batches" do
    field :status, :string, default: "pending"
    field :total_count, :integer
    field :completed_count, :integer, default: 0
    field :failed_count, :integer, default: 0
    has_many :uploads, GodsWheel.Sermons.SermonUpload, foreign_key: :batch_id
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(batch, attrs) do
    batch
    |> cast(attrs, [:status, :total_count, :completed_count, :failed_count])
    |> validate_required([:status, :total_count])
    |> validate_number(:total_count, greater_than: 0, less_than_or_equal_to: 10)
  end
end
