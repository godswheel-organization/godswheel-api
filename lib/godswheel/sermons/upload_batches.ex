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

    fields =
      %{}
      |> validate_batch_shape(sermons)
      |> merge_errors(validate_metadata(metadata))
      |> merge_errors(validate_sermons(sermons))

    if map_size(fields) > 0 do
      {:error, {:validation_errors, fields}}
    else
      with {:ok, scripture_validations} <- validate_scriptures(sermons),
           do: create_batch(metadata, sermons, scripture_validations)
    end
  end

  def create(_), do: {:error, {:validation_errors, %{"payload" => ["must be an object"]}}}

  def create_single(attrs) when is_map(attrs) do
    metadata = attrs["metadata"]
    sermon = attrs["sermon"]

    fields =
      %{}
      |> merge_errors(validate_metadata(metadata))
      |> merge_errors(validate_sermon(sermon))

    if map_size(fields) > 0 do
      {:error, {:validation_errors, fields}}
    else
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

  def create_single(_),
    do: {:error, {:validation_errors, %{"payload" => ["must be an object"]}}}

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

  defp validate_metadata(metadata) when is_map(metadata) do
    %{}
    |> validate_required_string(metadata, "language", "metadata.language", 100)
    |> validate_required_uuid(metadata, "speaker", "metadata.speaker")
  end

  defp validate_metadata(nil) do
    %{}
    |> put_error("metadata.language", "is required")
    |> put_error("metadata.speaker", "is required")
  end

  defp validate_metadata(_),
    do: %{"metadata" => ["must be an object"]}

  defp validate_batch_shape(fields, sermons) when is_list(sermons) do
    cond do
      sermons == [] -> put_error(fields, "sermons", "must contain at least one sermon")
      length(sermons) > @max_batch_size ->
        put_error(fields, "sermons", "must contain no more than #{@max_batch_size} sermons")
      true -> fields
    end
  end

  defp validate_batch_shape(fields, _),
    do: put_error(fields, "sermons", "must be a non-empty list")

  defp validate_sermons(sermons) when is_list(sermons) do
    sermons
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {sermon, index}, errors ->
      validate_sermon(sermon, "sermons[#{index}]")
      |> merge_errors(errors)
    end)
  end

  defp validate_sermons(_), do: %{}

  defp validate_sermon(sermon, prefix \\ "sermon")
  defp validate_sermon(sermon, prefix) when is_map(sermon) do
    %{}
    |> validate_required_string(sermon, "title", "#{prefix}.title", 200)
    |> validate_required_string(sermon, "description", "#{prefix}.description", 1_000)
    |> validate_optional_string(sermon, "source", "#{prefix}.source")
    |> validate_uuid_list(sermon, "categories", "#{prefix}.categories")
    |> validate_scriptures_field(sermon, "#{prefix}.scriptures")
    |> validate_audio_field(sermon, "#{prefix}.audio")
    |> validate_thumbnail_field(sermon, "#{prefix}.thumbnail")
    |> validate_publication_fields(sermon, prefix)
  end

  defp validate_sermon(_, prefix),
    do: %{"#{prefix}" => ["must be an object"]}

  defp validate_required_string(errors, attrs, key, field, max_length) do
    case Map.fetch(attrs, key) do
      :error -> put_error(errors, field, "is required")
      {:ok, value} when not is_binary(value) -> put_error(errors, field, "must be a string")
      {:ok, value} ->
        cond do
          String.trim(value) == "" -> put_error(errors, field, "can't be blank")
          String.length(value) > max_length ->
            put_error(errors, field, "must be at most #{max_length} characters")
          true -> errors
        end
    end
  end

  defp validate_optional_string(errors, attrs, key, field) do
    case Map.fetch(attrs, key) do
      :error -> errors
      {:ok, value} when is_binary(value) -> errors
      {:ok, _} -> put_error(errors, field, "must be a string")
    end
  end

  defp validate_required_uuid(errors, attrs, key, field) do
    case Map.fetch(attrs, key) do
      :error -> put_error(errors, field, "is required")
      {:ok, value} ->
        if valid_uuid?(value), do: errors, else: put_error(errors, field, "must be a valid UUID")
    end
  end

  defp validate_uuid_list(errors, attrs, key, field) do
    case Map.fetch(attrs, key) do
      :error -> put_error(errors, field, "is required")
      {:ok, values} when not is_list(values) -> put_error(errors, field, "must be a list of UUIDs")
      {:ok, []} -> put_error(errors, field, "must contain at least one UUID")
      {:ok, values} ->
        cond do
          not Enum.all?(values, &valid_uuid?/1) ->
            put_error(errors, field, "must contain only valid UUIDs")
          length(values) != length(Enum.uniq(values)) ->
            put_error(errors, field, "must not contain duplicate UUIDs")
          true -> errors
        end
    end
  end

  defp validate_scriptures_field(errors, attrs, field) do
    case Map.fetch(attrs, "scriptures") do
      :error -> put_error(errors, field, "is required")
      {:ok, scriptures} when not is_list(scriptures) ->
        put_error(errors, field, "must be a list")
      {:ok, []} -> put_error(errors, field, "must contain at least one reference")
      {:ok, scriptures} ->
        scriptures
        |> Enum.with_index()
        |> Enum.reduce(errors, fn {reference, index}, acc ->
          validate_scripture_payload(acc, reference, "#{field}[#{index}]")
        end)
    end
  end

  defp validate_scripture_payload(errors, reference, field) when is_map(reference) do
    errors
    |> validate_required_string(reference, "book", "#{field}.book", 100)
    |> validate_positive_integer(reference, "chapter", "#{field}.chapter")
    |> validate_positive_integer(reference, "start_verse", "#{field}.start_verse")
    |> validate_positive_integer(reference, "end_verse", "#{field}.end_verse")
  end

  defp validate_scripture_payload(errors, _, field),
    do: put_error(errors, field, "must be an object")

  defp validate_positive_integer(errors, attrs, key, field) do
    case Map.fetch(attrs, key) do
      :error -> put_error(errors, field, "is required")
      {:ok, value} when is_integer(value) and value > 0 -> errors
      {:ok, _} -> put_error(errors, field, "must be a positive integer")
    end
  end

  defp validate_audio_field(errors, attrs, field) do
    case Map.fetch(attrs, "audio") do
      :error -> put_error(errors, field, "is required")
      {:ok, audio} when is_map(audio) ->
        errors
        |> validate_required_string(audio, "filename", "#{field}.filename", 255)
        |> validate_required_string(audio, "content_type", "#{field}.content_type", 100)
        |> validate_positive_bounded_integer(audio, "size", "#{field}.size", @max_audio_size)
        |> validate_positive_integer(audio, "duration", "#{field}.duration")
        |> validate_audio_declaration(audio, field)
      {:ok, _} -> put_error(errors, field, "must be an object")
    end
  end

  defp validate_audio_declaration(errors, audio, field) do
    filename = audio["filename"]
    content_type = audio["content_type"]

    if is_binary(filename) and is_binary(content_type) do
      expected = Map.get(@audio_types, String.downcase(Path.extname(filename)))

      cond do
        is_nil(expected) -> put_error(errors, "#{field}.filename", "must have an MP3, M4A, or WAV extension")
        expected != content_type ->
          put_error(errors, "#{field}.content_type", "does not match the filename extension")
        true -> errors
      end
    else
      errors
    end
  end

  defp validate_positive_bounded_integer(errors, attrs, key, field, max) do
    case Map.fetch(attrs, key) do
      :error -> put_error(errors, field, "is required")
      {:ok, value} when is_integer(value) and value > 0 and value <= max -> errors
      {:ok, value} when is_integer(value) and value > max ->
        put_error(errors, field, "must not exceed #{max} bytes")
      {:ok, _} -> put_error(errors, field, "must be a positive integer")
    end
  end

  defp validate_thumbnail_field(errors, attrs, field) do
    case Map.get(attrs, "thumbnail") do
      nil -> errors
      thumbnail when is_map(thumbnail) ->
        errors
        |> validate_required_string(thumbnail, "filename", "#{field}.filename", 255)
        |> validate_required_string(thumbnail, "content_type", "#{field}.content_type", 100)
        |> validate_positive_bounded_integer(thumbnail, "size", "#{field}.size", @max_thumbnail_size)
        |> validate_thumbnail_declaration(thumbnail, field)
      _ -> put_error(errors, field, "must be an object when supplied")
    end
  end

  defp validate_thumbnail_declaration(errors, thumbnail, field) do
    filename = thumbnail["filename"]
    content_type = thumbnail["content_type"]

    if is_binary(filename) and is_binary(content_type) do
      extension = String.downcase(Path.extname(filename))

      cond do
        extension not in [".jpg", ".jpeg", ".png", ".webp"] ->
          put_error(errors, "#{field}.filename", "must have a JPEG, PNG, or WebP extension")
        content_type not in @image_types ->
          put_error(errors, "#{field}.content_type", "must be image/jpeg, image/png, or image/webp")
        true -> errors
      end
    else
      errors
    end
  end

  defp validate_publication_fields(errors, attrs, prefix) do
    case Map.fetch(attrs, "publication") do
      :error -> put_error(errors, "#{prefix}.publication", "is required")
      {:ok, publication} when publication in ["draft", "published"] -> errors
      {:ok, "scheduled"} ->
        date = attrs["scheduled_date"]
        time = attrs["scheduled_time"]

        errors
        |> validate_scheduled_date(date, "#{prefix}.scheduled_date")
        |> validate_scheduled_time(time, "#{prefix}.scheduled_time")
        |> validate_scheduled_future(date, time, prefix)
      {:ok, _} ->
        put_error(errors, "#{prefix}.publication", "must be draft, published, or scheduled")
    end
  end

  defp validate_scheduled_date(errors, date, field) when is_binary(date) do
    case Date.from_iso8601(date) do
      {:ok, _parsed_date} -> errors
      _ -> put_error(errors, field, "must be a valid ISO-8601 date")
    end
  end

  defp validate_scheduled_date(errors, _, field),
    do: put_error(errors, field, "is required and must be an ISO-8601 date")

  defp validate_scheduled_time(errors, time, field) when is_binary(time) do
    case parse_scheduled_time(time) do
      {:ok, _} -> errors
      _ -> put_error(errors, field, "must use the format hh:mm AM/PM")
    end
  end

  defp validate_scheduled_time(errors, _, field),
    do: put_error(errors, field, "is required and must use the format hh:mm AM/PM")

  defp validate_scheduled_future(errors, date, time, prefix)
       when is_binary(date) and is_binary(time) do
    with {:ok, parsed_date} <- Date.from_iso8601(date),
         {:ok, parsed_time} <- parse_scheduled_time(time),
         {:ok, datetime} <- DateTime.new(parsed_date, parsed_time, "Etc/UTC") do
      if DateTime.compare(datetime, DateTime.utc_now()) == :gt,
        do: errors,
        else: put_error(errors, "#{prefix}.scheduled_time", "must describe a future date and time")
    else
      _ -> errors
    end
  end

  defp validate_scheduled_future(errors, _date, _time, _prefix), do: errors

  defp put_error(errors, field, message),
    do: Map.update(errors, field, [message], &(&1 ++ [message]))

  defp merge_errors(left, right), do: Map.merge(left, right, fn _key, a, b -> a ++ b end)

  defp create_single_upload(batch_metadata, item, scripture_validation) do
    Repo.transaction(fn ->
      speaker = Repo.get(Speaker, batch_metadata["speaker"])
      if is_nil(speaker), do: Repo.rollback(:invalid_speaker)
      category_ids = item["categories"]
      categories = Repo.all(from category in Category, where: category.id in ^category_ids)
      if length(categories) != length(category_ids) do
        Repo.rollback({:invalid_categories, "sermon.categories"})
      end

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

  defp valid_uuid?(value) when is_binary(value), do: match?({:ok, _}, Ecto.UUID.cast(value))
  defp valid_uuid?(_), do: false

  defp validate_scriptures(sermons) do
    validations =
      Enum.map(sermons, fn item ->
        {:ok, result} = validate_references(Map.get(item, "scriptures", []))
        result
      end)

    {:ok, validations}
  end

  defp create_batch(batch_metadata, sermons, scripture_validations) do
    Repo.transaction(fn ->
      speaker = Repo.get(Speaker, batch_metadata["speaker"])
      if is_nil(speaker), do: Repo.rollback(:invalid_speaker)

      batch =
        Repo.insert!(
          SermonUploadBatch.changeset(%SermonUploadBatch{}, %{total_count: length(sermons)})
        )

      uploads =
        Enum.zip(sermons, scripture_validations)
        |> Enum.with_index()
        |> Enum.map(fn {{item, scripture_validation}, index} ->
          category_ids = item["categories"]
          categories = Repo.all(from category in Category, where: category.id in ^category_ids)

          if length(categories) != length(category_ids) do
            Repo.rollback({:invalid_categories, "sermons[#{index}].categories"})
          end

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
