defmodule GodsWheel.Repo.Migrations.EnforceNormalizedCategoryNameUniqueness do
  use Ecto.Migration

  def up do
    duplicates =
      repo().query!("""
      SELECT lower(btrim(name)) AS normalized_name
      FROM categories
      GROUP BY lower(btrim(name))
      HAVING COUNT(*) > 1
      LIMIT 1
      """).rows

    if duplicates != [] do
      raise "Cannot enforce category name uniqueness: existing categories contain names that differ only by case or surrounding whitespace. Resolve duplicates before migrating."
    end

    create unique_index(:categories, ["lower(btrim(name))"],
             name: :categories_normalized_name_index
           )
  end

  def down do
    drop_if_exists unique_index(:categories, ["lower(btrim(name))"],
                     name: :categories_normalized_name_index
                   )
  end
end
