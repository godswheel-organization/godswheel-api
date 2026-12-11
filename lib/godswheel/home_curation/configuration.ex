defmodule GodsWheel.HomeCuration.Configuration do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:key, :string, autogenerate: false}

  schema "home_curations" do
    field :draft_config, :map, default: %{}
    field :published_config, :map, default: %{}
    field :published_at, :utc_datetime_usec
    field :published_by_id, :binary_id
    field :lock_version, :integer, default: 1

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(configuration, attrs) do
    configuration
    |> cast(attrs, [
      :draft_config,
      :published_config,
      :published_at,
      :published_by_id,
      :lock_version
    ])
    |> validate_required([:draft_config, :published_config, :lock_version])
    |> validate_number(:lock_version, greater_than: 0)
    |> foreign_key_constraint(:published_by_id)
  end
end
