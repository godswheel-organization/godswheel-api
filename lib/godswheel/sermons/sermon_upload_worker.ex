defmodule GodsWheel.Sermons.SermonUploadWorker do
  use Oban.Worker, queue: :sermon_uploads, max_attempts: 10

  import Ecto.Query
  alias GodsWheel.Repo
  alias GodsWheel.Sermons.{Category, Scripture, Sermon, SermonUpload, SermonUploadBatch}
  alias GodsWheel.Sermons.Bible.ReferenceValidator

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"upload_id" => upload_id}}) do
    case Repo.get(SermonUpload, upload_id) do
      nil ->
        :ok

      %{status: "completed"} ->
        :ok

      upload ->
        Repo.update!(Ecto.Changeset.change(upload, status: "processing"))
        create_sermon(upload)
    end
  end

  defp create_sermon(upload) do
    metadata = upload.metadata
    scriptures = Map.get(metadata, "scriptures", [])

    with :ok <- ReferenceValidator.validate(scriptures),
         {:ok, sermon} <- insert_sermon(upload, metadata, scriptures) do
      if upload.batch_id, do: update_batch(upload.batch_id)
      _ = sermon
      :ok
    else
      {:error, :bible_api_unavailable} ->
        {:error, :bible_api_unavailable}

      {:error, reason} ->
        mark_failed(upload, reason)
        {:error, reason}
    end
  end

  defp insert_sermon(upload, metadata, scriptures) do
    Repo.transaction(fn ->
      case Repo.one(from sermon in Sermon, where: sermon.sermon_upload_id == ^upload.id) do
        %Sermon{} = sermon ->
          Repo.update!(Ecto.Changeset.change(upload, status: "completed", sermon_id: sermon.id))
          sermon

        nil ->
          category_ids = Map.get(metadata, "category_ids", [])
          categories = Repo.all(from category in Category, where: category.id in ^category_ids)

          if length(categories) != length(Enum.uniq(category_ids)),
            do: Repo.rollback(:invalid_categories)

          scripture_records =
            Enum.map(scriptures, &get_or_insert_scripture!/1)

          title = String.trim(metadata["title"])
          slug = slugify(title) <> "-" <> String.slice(upload.id, 0, 8)
          published_at = publication_datetime(metadata)

          changeset =
            Sermon.changeset(%Sermon{}, %{
              title: title,
              slug: slug,
              description: metadata["description"],
              source: metadata["source"],
              duration_seconds: upload.audio_duration,
              audio_url: upload.audio_key,
              thumbnail_url: upload.thumbnail_key,
              language: metadata["language"],
              speaker_id: metadata["speaker_id"],
              published_at: published_at,
              sermon_upload_id: upload.id
            })
            |> Ecto.Changeset.put_assoc(:categories, categories)
            |> Ecto.Changeset.put_assoc(:scriptures, scripture_records)

          sermon = Repo.insert!(changeset)

          Repo.update!(
            Ecto.Changeset.change(upload, status: "completed", sermon_id: sermon.id, error: nil)
          )

          sermon
      end
    end)
    |> case do
      {:ok, sermon} -> {:ok, sermon}
      {:error, reason} -> {:error, reason}
    end
  end

  defp get_or_insert_scripture!(attrs) do
    scripture_attrs = %{
      book: String.trim(attrs["book"]),
      chapter: attrs["chapter"],
      start_verse: attrs["start_verse"],
      end_verse: attrs["end_verse"]
    }

    changeset = Scripture.changeset(%Scripture{}, scripture_attrs)

    case Repo.insert(changeset, on_conflict: :nothing) do
      {:ok, _scripture} ->
        find_scripture!(scripture_attrs)

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp find_scripture!(attrs) do
    normalized_book = normalize_book(attrs.book)

    Repo.one!(
      from scripture in Scripture,
        where:
          fragment(
            "lower(regexp_replace(?, '[[:space:]]+', '', 'g')) = ?",
            scripture.book,
            ^normalized_book
          ) and
            scripture.chapter == ^attrs.chapter and
            scripture.start_verse == ^attrs.start_verse and
            scripture.end_verse == ^attrs.end_verse,
        limit: 1
    )
  end

  defp normalize_book(book) do
    book
    |> String.downcase()
    |> String.replace(~r/\s+/u, "")
  end

  defp publication_datetime(%{"publication" => "published"}), do: DateTime.utc_now()

  defp publication_datetime(%{
         "publication" => "scheduled",
         "scheduled_date" => date,
         "scheduled_time" => time
       }) do
    with {:ok, parsed_date} <- Date.from_iso8601(date),
         [_, hour, minute, period] <-
           Regex.run(~r/^(0[1-9]|1[0-2]):([0-5][0-9])\s(AM|PM)$/i, String.trim(time)),
         hour <- String.to_integer(hour) |> rem(12),
         hour <- if(String.upcase(period) == "PM", do: hour + 12, else: hour),
         {:ok, parsed_time} <- Time.new(hour, String.to_integer(minute), 0),
         {:ok, datetime} <- DateTime.new(parsed_date, parsed_time, "Etc/UTC") do
      datetime
    else
      _ -> nil
    end
  end

  defp publication_datetime(_), do: nil

  defp slugify(title) do
    title
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "-")
    |> String.trim("-")
    |> case do
      "" -> "sermon"
      slug -> slug
    end
  end

  defp mark_failed(upload, reason) do
    Repo.update(
      Ecto.Changeset.change(upload, status: "failed", error: %{message: inspect(reason)})
    )

    if upload.batch_id, do: update_batch(upload.batch_id)
  end

  defp update_batch(batch_id) do
    uploads = Repo.all(from upload in SermonUpload, where: upload.batch_id == ^batch_id)
    completed = Enum.count(uploads, &(&1.status == "completed"))
    failed = Enum.count(uploads, &(&1.status == "failed"))

    status =
      cond do
        completed + failed == length(uploads) and failed == 0 -> "completed"
        completed + failed == length(uploads) -> "completed_with_errors"
        true -> "processing"
      end

    Repo.update_all(from(batch in SermonUploadBatch, where: batch.id == ^batch_id),
      set: [
        completed_count: completed,
        failed_count: failed,
        status: status,
        updated_at: DateTime.utc_now()
      ]
    )
  end
end
