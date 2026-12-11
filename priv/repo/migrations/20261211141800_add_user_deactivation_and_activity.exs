defmodule GodsWheel.Repo.Migrations.AddUserDeactivationAndActivity do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :deactivated_at, :utc_datetime_usec
      add :last_active_at, :utc_datetime_usec
    end

    create index(:users, [:deactivated_at])
  end
end
