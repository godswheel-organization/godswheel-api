defmodule GodsWheel.Sermons.SermonReport do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses [:pending, :under_review, :resolved, :dismissed]

  schema "sermon_reports" do
    field :description, :string
    field :status, Ecto.Enum, values: @statuses, default: :pending
    field :deleted_at, :utc_datetime_usec

    belongs_to :sermon, GodsWheel.Sermons.Sermon
    belongs_to :user, GodsWheel.Accounts.User

    timestamps(type: :utc_datetime_usec)
  end

  def statuses, do: @statuses

  def create_changeset(report, attrs) do
    report
    |> cast(attrs, [:sermon_id, :user_id, :description])
    |> update_change(:description, &String.trim/1)
    |> validate_required([:sermon_id, :user_id, :description])
    |> validate_length(:description, min: 5, max: 5000)
    |> foreign_key_constraint(:sermon_id)
    |> foreign_key_constraint(:user_id)
    |> unique_constraint([:sermon_id, :user_id], name: :sermon_reports_sermon_id_user_id_index)
  end

  def status_changeset(report, attrs) do
    report
    |> cast(attrs, [:status])
    |> validate_required([:status])
  end
end
