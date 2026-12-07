defmodule GodsWheel.Repo.Migrations.AddAffiliationToSpeakers do
  use Ecto.Migration

  def change do
    alter table(:speakers) do
      add :affiliation, :string
    end
  end
end
