defmodule GodsWheel.Repo.Migrations.EnforceNormalizedScriptureUniqueness do
  use Ecto.Migration

  def up do
    execute """
    CREATE TEMPORARY TABLE scripture_duplicate_map ON COMMIT DROP AS
    SELECT
      id AS duplicate_id,
      first_value(id) OVER (
        PARTITION BY
          lower(regexp_replace(book, '[[:space:]]+', '', 'g')),
          chapter,
          start_verse,
          end_verse
        ORDER BY inserted_at, id
      ) AS canonical_id
    FROM scriptures
    """

    execute """
    INSERT INTO sermon_scriptures (sermon_id, scripture_id)
    SELECT associations.sermon_id, duplicates.canonical_id
    FROM sermon_scriptures AS associations
    JOIN scripture_duplicate_map AS duplicates
      ON duplicates.duplicate_id = associations.scripture_id
    WHERE duplicates.duplicate_id <> duplicates.canonical_id
    ON CONFLICT (sermon_id, scripture_id) DO NOTHING
    """

    execute """
    DELETE FROM sermon_scriptures AS associations
    USING scripture_duplicate_map AS duplicates
    WHERE associations.scripture_id = duplicates.duplicate_id
      AND duplicates.duplicate_id <> duplicates.canonical_id
    """

    execute """
    DELETE FROM scriptures AS scripture
    USING scripture_duplicate_map AS duplicates
    WHERE scripture.id = duplicates.duplicate_id
      AND duplicates.duplicate_id <> duplicates.canonical_id
    """

    create unique_index(
      :scriptures,
      [
        "lower(regexp_replace(book, '[[:space:]]+', '', 'g'))",
        :chapter,
        :start_verse,
        :end_verse
      ],
      name: :scriptures_normalized_reference_unique_index
    )
  end

  def down do
    drop_if_exists unique_index(
                     :scriptures,
                     [
                       "lower(regexp_replace(book, '[[:space:]]+', '', 'g'))",
                       :chapter,
                       :start_verse,
                       :end_verse
                     ],
                     name: :scriptures_normalized_reference_unique_index
                   )
  end
end
