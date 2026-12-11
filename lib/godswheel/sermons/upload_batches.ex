defmodule GodsWheel.Sermons.UploadBatches do
  import Ecto.Query
  alias GodsWheel.Repo
  alias GodsWheel.Storage
  alias GodsWheel.Sermons.{Category, SermonUpload, SermonUploadBatch, SermonUploadWorker, Speaker}

  @max_batch_size 5
  @max_audio_size 157_286_400
  @max_thumbnail_size 5_242_880
  @audio_types %{".mp3" => "audio/mpeg", ".m4a" => "audio/mp4", ".wav" => "audio/wav"}
  @image_types ["image/jpeg", "image/png", "image/webp"]

  def create(attrs) when is_map(attrs) do
    metadata = attrs["metadata"]
    sermons = attrs["sermons"]

    cond do
      not is_list(sermons) or sermons == [] or length(sermons) > @max_batch_size ->
        {:error, {:invalid_batch, "A batch must contain between 1 and 5 sermons."}}

      not valid_batch_metadata?(metadata) ->
        {:error,
         {:invalid_batch,
          "Batch metadata must contain a language, an existing speaker UUID, and at least one existing category UUID."}}

      true ->
        with :ok <- validate_sermons(sermons),
             {:ok, scripture_validations} <- validate_scriptures(sermons),
             do: create_batch(metadata, sermons, scripture_validations)
    end
  end

  def create(_), do: {:error, {:invalid_batch, "Invalid batch payload."}}

  def create_single(attrs) when is_map(attrs) do
    metadata = attrs["metadata"]
    sermon = attrs["sermon"]

    cond do
      not valid_single_metadata?(metadata) ->
        {:error,
         {:invalid_sermon_upload,
          "Metadata must contain a language, an existing speaker UUID, and at least one existing category UUID."}}

      not is_map(sermon) or not valid_sermon?(sermon) ->
        {:error,
         {:invalid_sermon_upload,
          "The sermon requires a title, description, an audio declaration with filename, content type, size and positive duration in seconds, at least one scripture reference, and valid publication details."}}

      true ->
        with {:ok, scripture_validation} <-
               validate_references(Map.get(sermon, "scriptures", [])),
             {:ok, upload} <- create_single_upload(metadata, sermon, scripture_validation) do
          {:ok,
           %{
             upload_id: upload.id,
             files: %{upload_id: upload.id},
             scripture_validation: scripture_validation
           }}
        end
    end
  end

  def create_single(_), do: {:error, {:invalid_sermon_upload, "Invalid sermon upload payload."}}

  def upload_single_file(upload_id, kind, %Plug.Upload{} = file)
      when kind in [:audio, :thumbnail] do
    with %SermonUpload{batch_id: nil} = upload <- Repo.get(SermonUpload, upload_id),
         {:ok, key, content_type, expected_size} <- upload_target(upload, kind),
         {:ok, actual_size} <- file_size(file.path),
         :ok <- validate_uploaded_file(file, kind, content_type, expected_size, actual_size),
         :ok <- Storage.upload_file(file.path, key, content_type) do
      {:ok, %{upload_id: upload.id, file: kind, uploaded: true}}
    else
      nil -> {:error, :not_found}
      {:error, _} = error -> error
      _ -> {:error, :invalid_upload}
    end
  end

  def upload_single_file(_, _, _), do: {:error, :invalid_upload}

  def finalize_single(upload_id) do
    case Repo.get(SermonUpload, upload_id) do
      %SermonUpload{batch_id: nil, status: status} = upload
      when status in ["pending", "failed"] ->
        with :ok <- Storage.object_exists?(upload.audio_key, upload.audio_size),
             :ok <- maybe_verify_thumbnail(upload),
             {:ok, _job} <- Oban.insert(SermonUploadWorker.new(%{upload_id: upload.id})) do
          Repo.update(Ecto.Changeset.change(upload, status: "queued"))
        end

      %SermonUpload{batch_id: nil, status: status}
      when status in ["queued", "processing", "completed"] ->
        {:ok, Repo.get!(SermonUpload, upload_id)}

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :invalid_upload_state}
    end
  end

  defp valid_single_metadata?(%{
         "language" => language,
         "speaker" => speaker_id,
         "categories" => categories
       })
       when is_binary(language) and is_binary(speaker_id) and is_list(categories) and
              categories != [] do
    String.trim(language) != "" and String.length(language) <= 100 and valid_uuid?(speaker_id) and
      Enum.all?(categories, &valid_uuid?/1) and
      length(categories) == length(Enum.uniq(categories))
  end

  defp valid_single_metadata?(_), do: false

  defp create_single_upload(batch_metadata, item, scripture_validation) do
    Repo.transaction(fn ->
      speaker = Repo.get(Speaker, batch_metadata["speaker"])
      if is_nil(speaker), do: Repo.rollback(:invalid_speaker)
      category_ids = batch_metadata["categories"]
      categories = Repo.all(from category in Category, where: category.id in ^category_ids)
      if length(categories) != length(category_ids), do: Repo.rollback(:invalid_categories)

      audio = item["audio"]
      id = Ecto.UUID.generate()

      audio_key =
        "sermon-uploads/standalone/#{id}/audio#{String.downcase(Path.extname(audio["filename"]))}"

      thumbnail = item["thumbnail"]

      thumbnail_key =
        if thumbnail,
          do:
            "sermon-uploads/standalone/#{id}/thumbnail#{String.downcase(Path.extname(thumbnail["filename"]))}"

      metadata = %{
        "title" => item["title"],
        "description" => item["description"],
        "source" => item["source"],
        "language" => batch_metadata["language"],
        "speaker_id" => speaker.id,
        "category_ids" => Enum.map(categories, & &1.id),
        "scriptures" => Map.get(item, "scriptures", []),
        "scripture_validation" => scripture_validation,
        "publication" => item["publication"],
        "scheduled_date" => item["scheduled_date"],
        "scheduled_time" => item["scheduled_time"]
      }

      Repo.insert!(
        SermonUpload.changeset(%SermonUpload{id: id}, %{
          metadata: metadata,
          audio_key: audio_key,
          audio_content_type: audio["content_type"],
          audio_size: audio["size"],
          audio_duration: audio["duration"],
          thumbnail_key: thumbnail_key,
          thumbnail_content_type: thumbnail && thumbnail["content_type"],
          thumbnail_size: thumbnail && thumbnail["size"]
        })
      )
    end)
    |> case do
      {:ok, upload} -> {:ok, upload}
      {:error, reason} -> {:error, reason}
    end
  end

  def upload_file(batch_id, upload_id, kind, %Plug.Upload{} = file)
      when kind in [:audio, :thumbnail] do
    with %SermonUpload{} = upload <- Repo.get_by(SermonUpload, id: upload_id, batch_id: batch_id),
         {:ok, key, content_type, expected_size} <- upload_target(upload, kind),
         {:ok, actual_size} <- file_size(file.path),
         :ok <- validate_uploaded_file(file, kind, content_type, expected_size, actual_size),
         :ok <- Storage.upload_file(file.path, key, content_type) do
      {:ok, %{upload_id: upload.id, file: kind, uploaded: true}}
    else
      nil -> {:error, :not_found}
      {:error, _} = error -> error
      _ -> {:error, :invalid_upload}
    end
  end

  def upload_file(_, _, _, _), do: {:error, :invalid_upload}

  def finalize(batch_id) do
    case Repo.get(SermonUploadBatch, batch_id) do
      nil ->
        {:error, :not_found}

      batch ->
        uploads = Repo.all(from upload in SermonUpload, where: upload.batch_id == ^batch.id)

        cond do
          batch.status == "deleting" ->
            {:error, :batch_expired}

          Enum.all?(uploads, &(&1.status in ["queued", "processing", "completed"])) ->
            {:ok, batch}

          true ->
            enqueue_uploads(batch, uploads)
        end
    end
  end

  defp valid_batch_metadata?(%{
         "language" => language,
         "speaker" => speaker_id,
         "categories" => categories
       })
       when is_binary(language) and is_binary(speaker_id) and is_list(categories) and
              categories != [] do
    String.trim(language) != "" and String.length(language) <= 100 and
      valid_uuid?(speaker_id) and Enum.all?(categories, &valid_uuid?/1) and
      length(categories) == length(Enum.uniq(categories))
  end

  defp valid_batch_metadata?(_), do: false

  defp validate_sermons(sermons) do
    Enum.reduce_while(sermons, :ok, fn item, :ok ->
      valid = is_map(item) and valid_sermon?(item)

      if valid,
        do: {:cont, :ok},
        else:
          {:halt,
           {:error,
            {:invalid_sermon_upload,
             "Each sermon requires a title, description, an audio declaration with filename, content type, size and positive duration in seconds, at least one scripture reference, and valid publication details."}}}
    end)
  end

  defp valid_sermon?(item) do
    title = item["title"]
    description = item["description"]
    scriptures = item["scriptures"]

    is_binary(title) and String.trim(title) != "" and String.length(title) <= 200 and
      is_binary(description) and String.trim(description) != "" and
      String.length(description) <= 1_000 and
      (is_nil(item["source"]) or is_binary(item["source"])) and
      is_list(scriptures) and scriptures != [] and
      Enum.all?(scriptures, &valid_scripture_payload?/1) and
      valid_audio?(item["audio"]) and valid_thumbnail?(item["thumbnail"]) and
      valid_publication?(item)
  end

  defp valid_publication?(%{"publication" => publication})
       when publication in ["draft", "published"], do: true

  defp valid_publication?(%{
         "publication" => "scheduled",
         "scheduled_date" => date,
         "scheduled_time" => time
       })
       when is_binary(date) and is_binary(time) do
    case scheduled_datetime(date, time) do
      {:ok, datetime} -> DateTime.compare(datetime, DateTime.utc_now()) == :gt
      _ -> false
    end
  end

  defp valid_publication?(_), do: false

  defp scheduled_datetime(date, time) do
    with {:ok, parsed_date} <- Date.from_iso8601(date),
         {:ok, parsed_time} <- parse_scheduled_time(time),
         {:ok, datetime} <- DateTime.new(parsed_date, parsed_time, "Etc/UTC") do
      {:ok, datetime}
    end
  end

  defp parse_scheduled_time(value) do
    case Regex.run(~r/^(0[1-9]|1[0-2]):([0-5][0-9])\s(AM|PM)$/i, String.trim(value)) do
      [_, hour, minute, period] ->
        hour = String.to_integer(hour) |> rem(12)
        hour = if String.upcase(period) == "PM", do: hour + 12, else: hour
        Time.new(hour, String.to_integer(minute), 0)

      _ ->
        {:error, :invalid_time}
    end
  end

  # Validate only the payload shape needed to persist a reference. Whether
  # the book, chapter, or verse actually exists is advisory and handled by the
  # Bible API validator.
  defp valid_scripture_payload?(%{
         "book" => book,
         "chapter" => chapter,
         "start_verse" => start_verse,
         "end_verse" => end_verse
       }) do
    is_binary(book) and String.trim(book) != "" and is_integer(chapter) and chapter > 0 and
      is_integer(start_verse) and start_verse > 0 and is_integer(end_verse) and end_verse > 0
  end

  defp valid_scripture_payload?(_), do: false

  defp valid_audio?(%{
         "filename" => filename,
         "content_type" => type,
         "size" => size,
         "duration" => duration
       })
       when is_binary(filename) and is_binary(type) and is_integer(size) and size > 0 and
              size <= @max_audio_size and is_integer(duration) and duration > 0 do
    String.trim(filename) != "" and
      Map.get(@audio_types, String.downcase(Path.extname(filename))) == type and
      type in Map.values(@audio_types)
  end

  defp valid_audio?(_), do: false

  defp valid_thumbnail?(nil), do: true

  defp valid_thumbnail?(%{"filename" => filename, "content_type" => type, "size" => size})
       when is_binary(filename) and is_binary(type) and is_integer(size) and size > 0 and
              size <= @max_thumbnail_size do
    String.downcase(Path.extname(filename)) in [".jpg", ".jpeg", ".png", ".webp"] and
      type in @image_types
  end

  defp valid_thumbnail?(_), do: false

  defp valid_uuid?(value) when is_binary(value), do: match?({:ok, _}, Ecto.UUID.cast(value))
  defp valid_uuid?(_), do: false

  defp validate_scriptures(sermons) do
    Enum.reduce_while(sermons, {:ok, []}, fn item, {:ok, validations} ->
      case validate_references(Map.get(item, "scriptures", [])) do
        {:ok, result} -> {:cont, {:ok, [result | validations]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, validations} -> {:ok, Enum.reverse(validations)}
      error -> error
    end
  end

  defp create_batch(batch_metadata, sermons, scripture_validations) do
    Repo.transaction(fn ->
      speaker = Repo.get(Speaker, batch_metadata["speaker"])
      if is_nil(speaker), do: Repo.rollback(:invalid_speaker)

      category_ids = batch_metadata["categories"]
      categories = Repo.all(from category in Category, where: category.id in ^category_ids)
      if length(categories) != length(category_ids), do: Repo.rollback(:invalid_categories)

      batch =
        Repo.insert!(
          SermonUploadBatch.changeset(%SermonUploadBatch{}, %{total_count: length(sermons)})
        )

      uploads =
        Enum.zip(sermons, scripture_validations)
        |> Enum.map(fn {item, scripture_validation} ->
          case create_upload(batch, batch_metadata, speaker, categories, item, scripture_validation) do
            {:ok, upload, files} -> %{upload_id: upload.id, upload: upload, files: files}
            {:error, reason} -> Repo.rollback(reason)
          end
        end)

      %{batch: batch, uploads: uploads}
    end)
    |> case do
      {:ok, result} -> {:ok, result}
      {:error, reason} -> {:error, reason}
    end
  end

  defp create_upload(batch, batch_metadata, speaker, categories, item, scripture_validation) do
    audio = item["audio"]
    id = Ecto.UUID.generate()

    audio_key =
      "sermon-uploads/#{batch.id}/#{id}/audio#{String.downcase(Path.extname(audio["filename"]))}"

    thumbnail = item["thumbnail"]

    thumbnail_key =
      if thumbnail,
        do:
          "sermon-uploads/#{batch.id}/#{id}/thumbnail#{String.downcase(Path.extname(thumbnail["filename"]))}"

    metadata = %{
      "title" => item["title"],
      "description" => item["description"],
      "source" => item["source"],
      "language" => batch_metadata["language"],
      "speaker_id" => speaker.id,
      "category_ids" => Enum.map(categories, & &1.id),
      "scriptures" => Map.get(item, "scriptures", []),
        "scripture_validation" => scripture_validation,
      "publication" => item["publication"],
      "scheduled_date" => item["scheduled_date"],
      "scheduled_time" => item["scheduled_time"]
    }

    with {:ok, upload} <-
           Repo.insert(
             SermonUpload.changeset(%SermonUpload{}, %{
               batch_id: batch.id,
               metadata: metadata,
               audio_key: audio_key,
               audio_content_type: audio["content_type"],
               audio_duration: audio["duration"],
               audio_size: audio["size"],
               thumbnail_key: thumbnail_key,
               thumbnail_content_type: thumbnail && thumbnail["content_type"],
               thumbnail_size: thumbnail && thumbnail["size"]
             })
           ) do
      {:ok, upload, %{upload_id: upload.id}}
    end
  end

  defp upload_target(upload, :audio),
    do: {:ok, upload.audio_key, upload.audio_content_type, upload.audio_size}

  defp upload_target(%{thumbnail_key: nil}, :thumbnail), do: {:error, :thumbnail_not_declared}

  defp upload_target(upload, :thumbnail),
    do: {:ok, upload.thumbnail_key, upload.thumbnail_content_type, upload.thumbnail_size}

  defp file_size(path) do
    case File.stat(path) do
      {:ok, %{size: size}} -> {:ok, size}
      {:error, _} -> {:error, :invalid_upload}
    end
  end

  defp validate_uploaded_file(file, kind, expected_type, expected_size, actual_size) do
    allowed = if kind == :audio, do: Map.values(@audio_types), else: @image_types

    cond do
      file.content_type != expected_type -> {:error, :content_type_mismatch}
      expected_type not in allowed -> {:error, :unsupported_content_type}
      actual_size != expected_size -> {:error, :file_size_mismatch}
      true -> :ok
    end
  end

  defp validate_references(refs), do: GodsWheel.Sermons.Bible.ReferenceValidator.validate(refs)

  defp enqueue_uploads(batch, uploads) do
    Repo.transaction(fn ->
      locked_batch =
        Repo.one!(
          from current in SermonUploadBatch, where: current.id == ^batch.id, lock: "FOR UPDATE"
        )

      if locked_batch.status == "deleting", do: Repo.rollback(:batch_expired)

      Enum.each(uploads, fn upload ->
        if upload.status not in ["queued", "processing", "completed"] do
          with :ok <- Storage.object_exists?(upload.audio_key, upload.audio_size),
               :ok <- maybe_verify_thumbnail(upload),
               {:ok, _job} <- Oban.insert(SermonUploadWorker.new(%{upload_id: upload.id})) do
            Repo.update!(Ecto.Changeset.change(upload, status: "queued"))
          else
            {:error, reason} -> Repo.rollback(reason)
          end
        end
      end)

      Repo.update!(Ecto.Changeset.change(locked_batch, status: "processing"))
    end)
    |> case do
      {:ok, updated} -> {:ok, updated}
      {:error, reason} -> {:error, reason}
    end
  end

  defp maybe_verify_thumbnail(%{thumbnail_key: nil}), do: :ok

  defp maybe_verify_thumbnail(upload),
    do: Storage.object_exists?(upload.thumbnail_key, upload.thumbnail_size)
end
