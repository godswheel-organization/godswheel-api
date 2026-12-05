defmodule GodsWheel.Sermons.UploadBatches do
  import Ecto.Query
  alias GodsWheel.Repo
  alias GodsWheel.Storage
  alias GodsWheel.Sermons.{Category, SermonUpload, SermonUploadBatch, SermonUploadWorker, Speaker}

  @max_batch_size 5
  @audio_types %{".mp3" => "audio/mpeg", ".m4a" => "audio/mp4", ".wav" => "audio/wav"}
  @image_types ["image/jpeg", "image/png", "image/webp"]

  def create(attrs) when is_map(attrs) do
    sermons = attrs["sermons"]

    cond do
      not is_list(sermons) or sermons == [] or length(sermons) > @max_batch_size ->
        {:error, {:invalid_batch, "A batch must contain between 1 and 5 sermons."}}

      true ->
        with :ok <- validate_metadata(sermons),
             :ok <- validate_scriptures(sermons) do
          create_batch(sermons)
        end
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

  defp create_batch(sermons) do
    Repo.transaction(fn ->
      batch =
        Repo.insert!(
          SermonUploadBatch.changeset(%SermonUploadBatch{}, %{total_count: length(sermons)})
        )

      uploads =
        Enum.map(sermons, fn item ->
          case create_upload(batch, item) do
            {:ok, upload, upload_info} ->
              %{upload_id: upload.id, upload: upload, files: upload_info}

            {:error, reason} ->
              Repo.rollback(reason)
          end
        end)

      %{batch: batch, uploads: uploads}
    end)
    |> case do
      {:ok, result} -> {:ok, result}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_metadata(sermons) do
    Enum.reduce_while(sermons, :ok, fn item, :ok ->
      metadata = if is_map(item), do: Map.get(item, "metadata", %{}), else: %{}
      audio = if is_map(item), do: Map.get(item, "audio", %{}), else: %{}

      with true <- is_map(item) and is_map(metadata) and is_map(audio),
           true <- valid_metadata?(metadata),
           true <- valid_audio?(audio),
           true <- valid_thumbnail?(Map.get(item, "thumbnail")) do
        {:cont, :ok}
      else
        _ ->
          {:halt,
           {:error, {:invalid_sermon_upload, "Invalid sermon metadata or file declaration."}}}
      end
    end)
  end

  defp valid_metadata?(metadata) do
    title = metadata["title"]
    description = metadata["description"]

    is_binary(title) and String.trim(title) != "" and String.length(title) <= 200 and
      valid_speaker_input?(metadata) and valid_category_input?(metadata) and
      metadata["language"] == "English" and
      (is_nil(description) or
         (is_binary(description) and String.length(description) <= 1_000)) and
      (is_nil(metadata["source"]) or is_binary(metadata["source"])) and
      is_list(Map.get(metadata, "scriptures", [])) and valid_publication?(metadata)
  end

  # Keep accepting the original ID fields while clients transition to the
  # explicit existing/new speaker and category declarations.
  defp valid_speaker_input?(%{"speaker" => declaration}),
    do: valid_speaker_declaration?(declaration)

  defp valid_speaker_input?(%{"speaker_id" => id}), do: valid_uuid?(id)
  defp valid_speaker_input?(_), do: false

  defp valid_speaker_declaration?(%{"type" => "existing", "id" => id}),
    do: valid_uuid?(id)

  defp valid_speaker_declaration?(%{"type" => "new", "name" => name} = speaker)
       when is_binary(name) do
    String.trim(name) != "" and String.length(name) <= 160 and
      optional_string?(speaker["description"])
  end

  defp valid_speaker_declaration?(_), do: false

  defp valid_category_input?(%{"categories" => categories}) when is_list(categories) do
    categories != [] and Enum.all?(categories, &valid_category_declaration?/1)
  end

  defp valid_category_input?(%{"category_ids" => ids}) when is_list(ids),
    do: ids != [] and Enum.all?(ids, &valid_uuid?/1)

  defp valid_category_input?(_), do: false

  defp valid_category_declaration?(%{"type" => "existing", "id" => id}),
    do: valid_uuid?(id)

  defp valid_category_declaration?(%{"type" => "new", "name" => name} = category)
       when is_binary(name) do
    String.trim(name) != "" and String.length(name) <= 120 and
      optional_string?(category["description"])
  end

  defp valid_category_declaration?(_), do: false

  defp optional_string?(nil), do: true
  defp optional_string?(value), do: is_binary(value)

  defp valid_uuid?(value) when is_binary(value), do: match?({:ok, _}, Ecto.UUID.cast(value))
  defp valid_uuid?(_), do: false

  defp valid_publication?(%{"publication" => "draft"}), do: true
  defp valid_publication?(%{"publication" => "published"}), do: true

  defp valid_publication?(%{"publication" => "scheduled", "published_at" => value})
       when is_binary(value),
       do: match?({:ok, _, _}, DateTime.from_iso8601(value))

  defp valid_publication?(_), do: false

  defp valid_audio?(%{"filename" => filename, "content_type" => type, "size" => size})
       when is_binary(filename) and is_binary(type) and is_integer(size) and size > 0 do
    Map.get(@audio_types, String.downcase(Path.extname(filename))) == type and
      type in Map.values(@audio_types)
  end

  defp valid_audio?(_), do: false

  defp valid_thumbnail?(nil), do: true

  defp valid_thumbnail?(%{"filename" => filename, "content_type" => type, "size" => size})
       when is_binary(filename) and is_binary(type) and is_integer(size) and size > 0 do
    String.downcase(Path.extname(filename)) in [".jpg", ".jpeg", ".png", ".webp"] and
      type in @image_types
  end

  defp valid_thumbnail?(_), do: false

  defp validate_scriptures(sermons) do
    Enum.reduce_while(sermons, :ok, fn item, :ok ->
      case validate_references(get_in(item, ["metadata", "scriptures"]) || []) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp create_upload(batch, item) do
    metadata = item["metadata"]
    audio = item["audio"]
    id = Ecto.UUID.generate()

    audio_key =
      "sermon-uploads/#{batch.id}/#{id}/audio#{String.downcase(Path.extname(audio["filename"]))}"

    thumbnail = item["thumbnail"]

    thumbnail_key =
      if thumbnail do
        "sermon-uploads/#{batch.id}/#{id}/thumbnail#{String.downcase(Path.extname(thumbnail["filename"]))}"
      end

    with {:ok, speaker} <- resolve_speaker(metadata),
         {:ok, categories} <- resolve_categories(metadata),
         normalized_metadata <- normalize_metadata(metadata, speaker, categories),
         {:ok, upload} <-
           Repo.insert(
             SermonUpload.changeset(%SermonUpload{}, %{
               batch_id: batch.id,
               metadata: normalized_metadata,
               audio_key: audio_key,
               audio_content_type: audio["content_type"],
               audio_size: audio["size"],
               thumbnail_key: thumbnail_key,
               thumbnail_content_type: thumbnail && thumbnail["content_type"],
               thumbnail_size: thumbnail && thumbnail["size"]
             })
           ) do
      {:ok, upload, %{upload_id: upload.id}}
    end
  end

  defp resolve_speaker(%{"speaker" => %{"type" => "existing", "id" => id}}),
    do: fetch_speaker(id)

  defp resolve_speaker(%{"speaker" => %{"type" => "new", "name" => name} = attrs}) do
    name = String.trim(name)

    existing_speaker =
      Repo.one(
        from speaker in Speaker,
          where: fragment("lower(?) = ?", speaker.name, ^String.downcase(name))
      )

    case existing_speaker do
      %Speaker{} = speaker ->
        {:ok, speaker}

      nil ->
        %Speaker{}
        |> Speaker.changeset(%{name: name, bio: attrs["description"]})
        |> Repo.insert()
    end
  end

  defp resolve_speaker(%{"speaker_id" => id}), do: fetch_speaker(id)

  defp fetch_speaker(id) do
    case Repo.get(Speaker, id) do
      nil -> {:error, :invalid_speaker_or_categories}
      speaker -> {:ok, speaker}
    end
  end

  defp resolve_categories(%{"categories" => declarations}) do
    Enum.reduce_while(declarations, {:ok, []}, fn declaration, {:ok, categories} ->
      case resolve_category(declaration) do
        {:ok, category} -> {:cont, {:ok, categories ++ [category]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, categories} -> {:ok, Enum.uniq_by(categories, & &1.id)}
      error -> error
    end
  end

  defp resolve_categories(%{"category_ids" => ids}) do
    categories = Repo.all(from category in Category, where: category.id in ^ids)

    if length(categories) == length(Enum.uniq(ids)) and length(ids) == length(Enum.uniq(ids)),
      do: {:ok, categories},
      else: {:error, :invalid_speaker_or_categories}
  end

  defp resolve_category(%{"type" => "existing", "id" => id}) do
    case Repo.get(Category, id) do
      nil -> {:error, :invalid_speaker_or_categories}
      category -> {:ok, category}
    end
  end

  defp resolve_category(%{"type" => "new", "name" => name} = attrs) do
    name = String.trim(name)

    existing_category =
      Repo.one(
        from category in Category,
          where: fragment("lower(?) = ?", category.name, ^String.downcase(name))
      )

    case existing_category do
      %Category{} = category ->
        {:ok, category}

      nil ->
        slug = unique_category_slug(name)

        %Category{}
        |> Category.changeset(%{name: name, slug: slug, description: attrs["description"]})
        |> Repo.insert()
    end
  end

  defp unique_category_slug(name) do
    slug = slugify(name)

    case Repo.get_by(Category, slug: slug) do
      nil -> slug
      _category -> String.slice(slug, 0, 125) <> "-" <> String.slice(Ecto.UUID.generate(), 0, 8)
    end
  end

  defp slugify(value) do
    value
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "-")
    |> String.trim("-")
    |> case do
      "" -> "category"
      slug -> slug
    end
  end

  defp normalize_metadata(metadata, speaker, categories) do
    metadata
    |> Map.put("speaker_id", speaker.id)
    |> Map.put("category_ids", Enum.map(categories, & &1.id))
    |> Map.delete("speaker")
    |> Map.delete("categories")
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

    IO.inspect(actual_size, label: "actual_size >>>>>>>>>>>>>>>>>>>>>>> ")
    IO.inspect(expected_size, label: "expected_size >>>>>>>>>>>>>>>>>>>>>>> ")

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
        Repo.one!(from current in SermonUploadBatch,
          where: current.id == ^batch.id,
          lock: "FOR UPDATE"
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
