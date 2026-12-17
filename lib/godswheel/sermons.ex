defmodule GodsWheel.Sermons do
  import Ecto.Query, warn: false

  alias GodsWheel.Repo

  alias GodsWheel.Sermons.{
    Category,
    Scripture,
    Sermon,
    SermonBookmark,
    SermonNote,
    SermonProgress,
    Speaker,
    ProgressBuffer,
    SermonStorageCleanupWorker
  }

  @default_limit 20
  @max_limit 100
  @sermon_summary_fields [
    :id,
    :title,
    :slug,
    :thumbnail_url,
    :duration_seconds,
    :published_at,
    :speaker_id
  ]
  def list_sermons(params \\ %{}, user \\ nil) do
    with {:ok, status} <- publication_status_filter(params, user) do
      list_sermons_query(sermons_query(user), params, status)
    end
  end

  def list_bookmarked_sermons(user_id, params \\ %{}) do
    with {:ok, nil} <- publication_status_filter(params, nil) do
      bookmark_query =
        from bookmark in SermonBookmark,
          where:
            bookmark.user_id == ^user_id and
              bookmark.sermon_id == parent_as(:sermon).id

      query =
        published_sermons_query()
        |> where([sermon: _sermon], exists(subquery(bookmark_query)))

      list_sermons_query(query, params)
    end
  end

  def get_sermon_progress(user_id, sermon_id) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         true <- published_sermon?(sermon_id) do
      progress =
        Repo.one(
          from progress in SermonProgress,
            where: progress.user_id == ^user_id and progress.sermon_id == ^sermon_id
        )

      {:ok, progress}
    else
      _ -> {:error, :not_found}
    end
  end

  def save_sermon_progress(user_id, sermon_id, position_seconds)
      when is_integer(position_seconds) and position_seconds >= 0 do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         true <- published_sermon?(sermon_id) do
      ProgressBuffer.put(user_id, sermon_id, position_seconds)
    else
      _ -> {:error, :not_found}
    end
  end

  def save_sermon_progress(_user_id, _sermon_id, _position_seconds),
    do: {:error, :invalid_position}

  def get_sermon_note(user_id, sermon_id) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         true <- published_sermon?(sermon_id) do
      note =
        Repo.one(
          from note in SermonNote,
            where: note.user_id == ^user_id and note.sermon_id == ^sermon_id
        )

      {:ok, note}
    else
      _ -> {:error, :not_found}
    end
  end

  def save_sermon_note(user_id, sermon_id, content) when is_binary(content) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         true <- published_sermon?(sermon_id) do
      now = DateTime.utc_now()

      %SermonNote{user_id: user_id, sermon_id: sermon_id}
      |> SermonNote.changeset(%{content: content})
      |> Repo.insert(
        on_conflict: [set: [content: content, updated_at: now]],
        conflict_target: [:user_id, :sermon_id],
        returning: true
      )
    else
      _ -> {:error, :not_found}
    end
  end

  def save_sermon_note(_user_id, _sermon_id, _content), do: {:error, :invalid_content}

  def create_sermon_bookmark(user_id, sermon_id) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         true <- published_sermon?(sermon_id) do
      %SermonBookmark{user_id: user_id, sermon_id: sermon_id}
      |> Ecto.Changeset.change()
      |> Repo.insert(on_conflict: :nothing, conflict_target: [:user_id, :sermon_id])
      |> case do
        {:ok, _bookmark} -> :ok
        error -> error
      end
    else
      _ -> {:error, :not_found}
    end
  end

  def delete_sermon_bookmark(user_id, sermon_id) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id) do
      {count, _} =
        Repo.delete_all(
          from bookmark in SermonBookmark,
            where: bookmark.user_id == ^user_id and bookmark.sermon_id == ^sermon_id
        )

      if count > 0, do: :ok, else: {:error, :not_found}
    else
      _ -> {:error, :not_found}
    end
  end

  defp sermons_query(%{is_admin: true}) do
    all_sermons_query()
  end

  defp sermons_query(_user), do: published_sermons_query()

  defp all_sermons_query do
    speaker_query =
      from speaker in Speaker,
        select: struct(speaker, [:id, :name, :affiliation])

    category_query =
      from category in Category,
        select: struct(category, [:id, :name, :slug])

    from(sermon in Sermon, as: :sermon)
    |> select([sermon], struct(sermon, ^@sermon_summary_fields))
    |> preload([sermon], speaker: ^speaker_query, categories: ^category_query)
  end

  defp published_sermons_query do
    speaker_query =
      from speaker in Speaker,
        select: struct(speaker, [:id, :name, :affiliation])

    category_query =
      from category in Category,
        select: struct(category, [:id, :name, :slug])

    Sermon.published(from sermon in Sermon, as: :sermon)
    |> select([sermon], struct(sermon, ^@sermon_summary_fields))
    |> preload([sermon], speaker: ^speaker_query, categories: ^category_query)
  end

  defp list_sermons_query(query, params, status \\ nil) do
    with {:ok, pagination} <- pagination(params),
         {:ok, filters} <- sermon_filters(params),
         {:ok, shuffle?} <- shuffle_option(params) do
      query = apply_sermon_filters(query, filters)
      query = maybe_filter_publication_status(query, status)
      query = order_sermons(query, filters.sort)
      total_entries = count_entries(query)

      entries =
        if shuffle? do
          query
          |> Repo.all()
          |> diversify_by_speaker()
          |> Enum.drop((pagination.page - 1) * pagination.limit)
          |> Enum.take(pagination.limit)
        else
          query
          |> limit(^pagination.limit)
          |> offset(^((pagination.page - 1) * pagination.limit))
          |> Repo.all()
        end

      {:ok, %{entries: entries, meta: pagination_meta(pagination, total_entries)}}
    end
  end

  defp shuffle_option(params) do
    case Map.get(params, "shuffle") do
      nil -> {:ok, false}
      value when value in [true, "true"] -> {:ok, true}
      value when value in [false, "false"] -> {:ok, false}
      _ -> {:error, {:invalid_filter, "shuffle", "must be true or false"}}
    end
  end

  defp diversify_by_speaker(sermons) do
    sermons
    |> Enum.group_by(& &1.speaker_id)
    |> Map.values()
    |> Enum.shuffle()
    |> interleave_speaker_groups()
  end

  defp interleave_speaker_groups([]), do: []

  defp interleave_speaker_groups(groups) do
    heads = Enum.map(groups, &hd/1)

    tails =
      groups
      |> Enum.map(&tl/1)
      |> Enum.reject(&(&1 == []))

    heads ++ interleave_speaker_groups(tails)
  end

  def count_sermons_in_category(category_id, user \\ nil) do
    with {:ok, category_id} <- cast_uuid(category_id),
         %Category{} <- Repo.get(Category, category_id) do
      query =
        from sermon in sermon_visibility_query(user),
          join: category in assoc(sermon, :categories),
          where: category.id == ^category_id

      {:ok, Repo.aggregate(query, :count, :id)}
    else
      :error -> {:error, :invalid_category_id}
      nil -> {:error, :category_not_found}
    end
  end

  defp sermon_visibility_query(%{is_admin: true}), do: Sermon
  defp sermon_visibility_query(_user), do: Sermon.published()

  defp published_sermon?(sermon_id) do
    Repo.exists?(from sermon in Sermon.published(), where: sermon.id == ^sermon_id)
  end

  defp cast_uuid(value) when is_binary(value), do: Ecto.UUID.cast(value)
  defp cast_uuid(_value), do: :error

  def get_sermon(id, user \\ nil)

  def get_sermon(id, user) when is_binary(id) do
    case Repo.one(
           from(sermon in sermon_visibility_query(user),
             where: sermon.id == ^id,
             preload: [:speaker, :categories, :scriptures]
           )
         ) do
      nil -> {:error, :not_found}
      sermon -> {:ok, sermon}
    end
  end

  def get_sermon(_id, _user), do: {:error, :not_found}

  def get_sermon_audio(id, user \\ nil)

  def get_sermon_audio(id, user) when is_binary(id) do
    case Repo.one(
           from(sermon in sermon_visibility_query(user),
             where: sermon.id == ^id,
             select: {sermon.id, sermon.audio_url}
           )
         ) do
      nil ->
        {:error, :not_found}

      {_sermon_id, audio_key} when is_binary(audio_key) ->
        if String.trim(audio_key) == "" do
          {:error, :audio_not_found}
        else
          {:ok, audio_key}
        end

      {_sermon_id, nil} ->
        {:error, :audio_not_found}
    end
  end

  def get_sermon_audio(_id, _user), do: {:error, :not_found}

  def get_sermon_thumbnail(id, user \\ nil)

  def get_sermon_thumbnail(id, user) when is_binary(id) do
    case Repo.one(
           from(sermon in sermon_visibility_query(user),
             where: sermon.id == ^id,
             select: {sermon.id, sermon.thumbnail_url}
           )
         ) do
      nil ->
        {:error, :not_found}

      {_sermon_id, thumbnail_key} when is_binary(thumbnail_key) ->
        if String.trim(thumbnail_key) == "" do
          {:error, :thumbnail_not_found}
        else
          {:ok, thumbnail_key}
        end

      {_sermon_id, nil} ->
        {:error, :thumbnail_not_found}
    end
  end

  def get_sermon_thumbnail(_id, _user), do: {:error, :not_found}

  @editable_sermon_fields [
    :title,
    :description,
    :source,
    :language,
    :speaker_id,
    :duration_seconds
  ]

  def update_sermon(id, attrs) when is_map(attrs) do
    with {:ok, sermon_id} <- cast_uuid(id),
         {:ok, attrs} <- normalize_sermon_update(attrs) do
      scripture_validation = Map.get(attrs, :scripture_validation)
      attrs = Map.delete(attrs, :scripture_validation)

      result =
        try do
          Repo.transaction(fn ->
            sermon =
              Repo.one(
                from sermon in Sermon,
                  where: sermon.id == ^sermon_id,
                  lock: "FOR UPDATE"
              ) || Repo.rollback(:not_found)

            attrs =
              if is_binary(Map.get(attrs, :title)) do
                Map.put(attrs, :slug, build_sermon_slug(attrs.title, sermon.id))
              else
                attrs
              end

            changeset = Sermon.changeset(sermon, attrs)

            changeset =
              if Map.has_key?(attrs, :scriptures) do
                sermon = Repo.preload(sermon, :scriptures)
                changeset = Sermon.changeset(sermon, attrs)
                scriptures = fetch_scriptures!(attrs.scriptures)
                Ecto.Changeset.put_assoc(changeset, :scriptures, scriptures)
              else
                changeset
              end

            case Repo.update(changeset) do
              {:ok, updated_sermon} ->
                if Map.has_key?(attrs, :category_ids) do
                  replace_sermon_categories!(updated_sermon.id, attrs.category_ids)
                end

                Repo.preload(updated_sermon, [:speaker, :categories, :scriptures], force: true)

              {:error, changeset} ->
                Repo.rollback(changeset)
            end
          end)
        rescue
          error in Postgrex.Error ->
            if error.postgres[:code] == :foreign_key_violation do
              {:error, {:validation_errors, %{"category_ids" => ["contains an unknown category UUID"]}}}
            else
              reraise error, __STACKTRACE__
            end
        end

      case result do
        {:ok, sermon} when is_list(scripture_validation) ->
          {:ok, sermon, scripture_validation}

        {:ok, sermon} ->
          {:ok, sermon}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def update_sermon(_id, _attrs), do: {:error, :invalid_attributes}

  defp replace_sermon_categories!(sermon_id, category_ids) do
    # Raw table queries do not carry Ecto schema type information, so UUIDs
    # must be encoded to PostgreSQL's 16-byte representation explicitly.
    sermon_id = Ecto.UUID.dump!(sermon_id)

    Repo.delete_all(
      from category in "sermon_categories",
        where: field(category, :sermon_id) == ^sermon_id
    )

    rows =
      Enum.map(category_ids, fn category_id ->
        %{sermon_id: sermon_id, category_id: Ecto.UUID.dump!(category_id)}
      end)

    Repo.insert_all("sermon_categories", rows)
  end

  def delete_sermons(ids) when is_list(ids) do
    ids =
      ids
      |> MapSet.new()
      |> MapSet.to_list()

    with true <- ids != [],
         {:ok, sermon_ids} <- cast_uuid_list(ids) do
      Repo.transaction(fn ->
        sermons =
          Repo.all(
            from sermon in Sermon,
              where: sermon.id in ^sermon_ids,
              lock: "FOR UPDATE"
          )

        if length(sermons) != length(sermon_ids), do: Repo.rollback(:not_found)

        object_keys =
          sermons
          |> Enum.flat_map(&[&1.audio_url, &1.thumbnail_url])
          |> Enum.filter(&storage_object_key?/1)
          |> Enum.uniq()

        Repo.update_all(
          from(sermon in Sermon, where: sermon.id in ^sermon_ids),
          set: [sermon_upload_id: nil, updated_at: DateTime.utc_now()]
        )

        {deleted_count, _} =
          Repo.delete_all(from sermon in Sermon, where: sermon.id in ^sermon_ids)

        if deleted_count != length(sermon_ids), do: Repo.rollback(:delete_failed)

        if object_keys != [] do
          case %{"object_keys" => object_keys}
               |> SermonStorageCleanupWorker.new()
               |> Oban.insert() do
            {:ok, _job} -> :ok
            {:error, reason} -> Repo.rollback({:cleanup_enqueue_failed, reason})
          end
        end

        %{deleted_count: deleted_count, deleted_ids: sermon_ids}
      end)
      |> case do
        {:ok, result} -> {:ok, result}
        {:error, reason} -> {:error, reason}
      end
    else
      false -> {:error, :empty_ids}
      {:error, _} = error -> error
    end
  end

  def delete_sermons(_ids), do: {:error, :invalid_ids}

  defp normalize_sermon_update(attrs) do
    case validate_sermon_update_fields(attrs) do
      fields when map_size(fields) > 0 ->
        {:error, {:validation_errors, fields}}

      _ ->
        normalize_valid_sermon_update(attrs)
    end
  end

  defp normalize_valid_sermon_update(attrs) do
    attrs =
      Enum.reduce(@editable_sermon_fields, %{}, fn field, acc ->
        key = Atom.to_string(field)
        if Map.has_key?(attrs, key), do: Map.put(acc, field, attrs[key]), else: acc
      end)
      |> maybe_put_from_string(attrs, "category_ids", :category_ids)
      |> maybe_put_from_string(attrs, "scriptures", :scriptures)
      |> maybe_put_from_string(attrs, "publication", :publication)
      |> maybe_put_from_string(attrs, "published_at", :published_at)

    with {:ok, attrs} <- normalize_publication(attrs),
         {:ok, attrs} <- normalize_category_ids(attrs),
         {:ok, attrs} <- normalize_scriptures(attrs) do
      attrs =
        Map.take(
          attrs,
          @editable_sermon_fields ++
            [:published_at, :category_ids, :scriptures, :scripture_validation]
        )

      if map_size(attrs) == 0, do: {:error, :empty_update}, else: {:ok, attrs}
    end
  end

  defp validate_sermon_update_fields(attrs) do
    %{}
    |> validate_optional_string_field(attrs, "title", 200, true)
    |> validate_optional_string_field(attrs, "description", 1_000, false)
    |> validate_optional_string_field(attrs, "source", nil, false)
    |> validate_optional_string_field(attrs, "language", nil, false)
    |> validate_optional_uuid_field(attrs, "speaker_id")
    |> validate_optional_positive_integer_field(attrs, "duration_seconds")
    |> validate_optional_uuid_list_field(attrs, "category_ids")
    |> validate_optional_scriptures_field(attrs, "scriptures")
    |> validate_publication_update_fields(attrs)
  end

  defp validate_optional_string_field(errors, attrs, key, max_length, non_empty?) do
    case Map.fetch(attrs, key) do
      :error -> errors
      {:ok, value} when is_binary(value) ->
        cond do
          non_empty? and String.trim(value) == "" ->
            put_validation_error(errors, key, "can't be blank")
          is_integer(max_length) and String.length(value) > max_length ->
            put_validation_error(errors, key, "must be at most #{max_length} characters")
          true -> errors
        end
      {:ok, _} -> put_validation_error(errors, key, "must be a string")
    end
  end

  defp validate_optional_uuid_field(errors, attrs, key) do
    case Map.fetch(attrs, key) do
      :error -> errors
      {:ok, value} when is_binary(value) ->
        if match?({:ok, _}, Ecto.UUID.cast(value)),
          do: errors,
          else: put_validation_error(errors, key, "must be a valid UUID")
      {:ok, _} ->
        put_validation_error(errors, key, "must be a valid UUID")
    end
  end

  defp validate_optional_positive_integer_field(errors, attrs, key) do
    case Map.fetch(attrs, key) do
      :error -> errors
      {:ok, value} when is_integer(value) and value > 0 -> errors
      {:ok, _} -> put_validation_error(errors, key, "must be a positive integer")
    end
  end

  defp validate_optional_uuid_list_field(errors, attrs, key) do
    case Map.fetch(attrs, key) do
      :error -> errors
      {:ok, values} when is_list(values) and values != [] ->
        if Enum.all?(values, fn value -> match?({:ok, _}, Ecto.UUID.cast(value)) end),
          do: errors,
          else: put_validation_error(errors, key, "must contain only valid UUIDs")
      {:ok, _} -> put_validation_error(errors, key, "must be a non-empty list of UUIDs")
    end
  end

  defp validate_optional_scriptures_field(errors, attrs, key) do
    case Map.fetch(attrs, key) do
      :error -> errors
      {:ok, scriptures} when is_list(scriptures) ->
        scriptures
        |> Enum.with_index()
        |> Enum.reduce(errors, fn {reference, index}, acc ->
          validate_scripture_update_reference(acc, reference, "#{key}[#{index}]")
        end)
      {:ok, _} -> put_validation_error(errors, key, "must be a list")
    end
  end

  defp validate_scripture_update_reference(errors, reference, field) when is_map(reference) do
    errors
    |> validate_scripture_string(reference, "book", "#{field}.book")
    |> validate_scripture_positive_integer(reference, "chapter", "#{field}.chapter")
    |> validate_scripture_positive_integer(reference, "start_verse", "#{field}.start_verse")
    |> validate_scripture_positive_integer(reference, "end_verse", "#{field}.end_verse")
  end

  defp validate_scripture_update_reference(errors, _, field),
    do: put_validation_error(errors, field, "must be an object")

  defp validate_scripture_string(errors, attrs, key, field) do
    case Map.fetch(attrs, key) do
      {:ok, value} when is_binary(value) and byte_size(value) > 0 ->
        if String.trim(value) == "",
          do: put_validation_error(errors, field, "must be a non-empty string"),
          else: errors
      {:ok, _} -> put_validation_error(errors, field, "must be a non-empty string")
      :error -> put_validation_error(errors, field, "is required")
    end
  end

  defp validate_scripture_positive_integer(errors, attrs, key, field) do
    case Map.fetch(attrs, key) do
      {:ok, value} when is_integer(value) and value > 0 -> errors
      {:ok, _} -> put_validation_error(errors, field, "must be a positive integer")
      :error -> put_validation_error(errors, field, "is required")
    end
  end

  defp validate_publication_update_fields(errors, attrs) do
    errors =
      case Map.fetch(attrs, "publication") do
        :error -> errors
        {:ok, value} when value in ["draft", "published", "scheduled"] -> errors
        {:ok, _} -> put_validation_error(errors, "publication", "must be draft, published, or scheduled")
      end

    case Map.fetch(attrs, "published_at") do
      :error ->
        if attrs["publication"] == "scheduled",
          do: put_validation_error(errors, "published_at", "is required for scheduled publication"),
          else: errors

      {:ok, value} when is_binary(value) ->
        case DateTime.from_iso8601(value) do
          {:ok, datetime, _offset} ->
            if attrs["publication"] == "scheduled" and DateTime.compare(datetime, DateTime.utc_now()) != :gt,
              do: put_validation_error(errors, "published_at", "must be in the future"),
              else: errors
          _ -> put_validation_error(errors, "published_at", "must be a valid ISO-8601 timestamp")
        end

      {:ok, _} ->
        put_validation_error(errors, "published_at", "must be a valid ISO-8601 timestamp")
    end
  end

  defp put_validation_error(errors, field, message),
    do: Map.update(errors, field, [message], &(&1 ++ [message]))

  defp maybe_put_from_string(acc, source, key, atom) do
    if Map.has_key?(source, key), do: Map.put(acc, atom, source[key]), else: acc
  end

  defp normalize_publication(%{publication: "draft"} = attrs),
    do: {:ok, attrs |> Map.delete(:publication) |> Map.put(:published_at, nil)}

  defp normalize_publication(%{publication: "published"} = attrs),
    do: {:ok, attrs |> Map.delete(:publication) |> Map.put(:published_at, DateTime.utc_now())}

  defp normalize_publication(%{publication: "scheduled", published_at: value} = attrs)
       when is_binary(value) do
    with {:ok, datetime, _offset} <- DateTime.from_iso8601(value),
         :gt <- DateTime.compare(datetime, DateTime.utc_now()) do
      {:ok, Map.put(Map.delete(attrs, :publication), :published_at, datetime)}
    else
      _ ->
        {:error,
         {:invalid_publication, "scheduled sermons require a future published_at timestamp"}}
    end
  end

  defp normalize_publication(%{publication: _}),
    do: {:error, {:invalid_publication, "must be draft, published, or scheduled"}}

  defp normalize_publication(attrs), do: {:ok, attrs}

  defp normalize_category_ids(attrs) do
    case Map.fetch(attrs, :category_ids) do
      :error ->
        {:ok, attrs}

      {:ok, ids} when is_list(ids) and ids != [] ->
        with {:ok, ids} <- cast_uuid_list(ids) do
          {:ok, Map.put(attrs, :category_ids, ids |> MapSet.new() |> MapSet.to_list())}
        end

      {:ok, _} ->
        {:error, {:invalid_categories, "category_ids must be a non-empty list of UUIDs"}}
    end
  end

  defp normalize_scriptures(attrs) do
    case Map.fetch(attrs, :scriptures) do
      :error ->
        {:ok, attrs}

      {:ok, scriptures} when is_list(scriptures) ->
        if Enum.all?(scriptures, &valid_scripture_payload?/1) do
          # Scripture existence is advisory. An unavailable or rejecting Bible
          # API must not prevent an administrator from updating sermon metadata.
          {:ok, validation} = GodsWheel.Sermons.Bible.ReferenceValidator.validate(scriptures)

          {:ok,
           attrs
           |> Map.put(:scriptures, scriptures)
           |> Map.put(:scripture_validation, validation)}
        else
          {:error,
           {:invalid_scriptures,
            "Each scripture requires a book, positive chapter, and positive start_verse and end_verse integers."}}
        end

      {:ok, _} ->
        {:error, {:invalid_scriptures, "scriptures must be a list"}}
    end
  end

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

  defp fetch_scriptures!(references) do
    Enum.map(references, fn attrs ->
      attrs = %{
        book: attrs["book"],
        chapter: attrs["chapter"],
        start_verse: attrs["start_verse"],
        end_verse: attrs["end_verse"]
      }

      changeset = Scripture.changeset(%Scripture{}, attrs)

      case Repo.insert(changeset,
             on_conflict: :nothing,
             conflict_target: [:book, :chapter, :start_verse, :end_verse],
             returning: true
           ) do
        {:ok, scripture} when not is_nil(scripture.id) -> scripture
        {:ok, _} -> Repo.get_by!(Scripture, attrs)
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp cast_uuid_list(ids) do
    Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
      case Ecto.UUID.cast(id) do
        {:ok, uuid} -> {:cont, {:ok, [uuid | acc]}}
        :error -> {:halt, {:error, :invalid_ids}}
      end
    end)
    |> case do
      {:ok, ids} -> {:ok, Enum.reverse(ids)}
      error -> error
    end
  end

  defp build_sermon_slug(title, sermon_id) do
    slug =
      title
      |> String.trim()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/u, "-")
      |> String.trim("-")
      |> case do
        "" -> "sermon"
        value -> value
      end

    slug <> "-" <> String.slice(sermon_id, 0, 8)
  end

  defp storage_object_key?(value) when is_binary(value) do
    value != "" and not String.starts_with?(value, ["http://", "https://"])
  end

  defp storage_object_key?(_), do: false

  def list_categories(params \\ %{}) do
    with {:ok, pagination} <- pagination(params),
         {:ok, search} <- optional_string(params, "search"),
         {:ok, sort} <- catalogue_sort(params),
         {:ok, order} <- catalogue_order(params) do
      query = from(category in Category) |> apply_name_search(search)
      total_entries = Repo.aggregate(query, :count, :id)

      entries =
        query
        |> order_catalogue(sort, order, :category)
        |> limit(^pagination.limit)
        |> offset(^((pagination.page - 1) * pagination.limit))
        |> Repo.all()

      {:ok, %{entries: entries, meta: pagination_meta(pagination, total_entries)}}
    end
  end

  def list_speakers(params \\ %{}) do
    with {:ok, pagination} <- pagination(params),
         {:ok, search} <- optional_string(params, "search"),
         {:ok, affiliation} <- optional_string(params, "affiliation"),
         {:ok, sort} <- catalogue_sort(params),
         {:ok, order} <- catalogue_order(params) do
      query = from(speaker in Speaker) |> apply_name_search(search)

      query =
        if affiliation,
          do: where(query, [speaker], ilike(speaker.affiliation, ^"%#{affiliation}%")),
          else: query

      total_entries = Repo.aggregate(query, :count, :id)

      entries =
        query
        |> order_catalogue(sort, order, :speaker)
        |> limit(^pagination.limit)
        |> offset(^((pagination.page - 1) * pagination.limit))
        |> Repo.all()

      {:ok, %{entries: entries, meta: pagination_meta(pagination, total_entries)}}
    end
  end

  def get_category(id), do: get_catalogue_record(Category, id)
  def get_speaker(id), do: get_catalogue_record(Speaker, id)

  def create_category(attrs) do
    attrs = stringify_keys(attrs)
    name = attrs["name"] || ""
    attrs = Map.put_new(attrs, "slug", category_slug(name))
    %Category{} |> Category.changeset(attrs) |> Repo.insert()
  end

  def update_category(id, attrs) do
    with {:ok, category} <- get_category(id) do
      attrs = stringify_keys(attrs)

      attrs =
        if Map.has_key?(attrs, "name") and not Map.has_key?(attrs, "slug"),
          do: Map.put(attrs, "slug", category_slug(attrs["name"])),
          else: attrs

      category |> Category.changeset(attrs) |> Repo.update()
    end
  end

  def delete_category(id) do
    with {:ok, category} <- get_category(id) do
      if Repo.exists?(
           from association in "sermon_categories",
             where: type(field(association, :category_id), :binary_id) == ^category.id
         ) do
        {:error, :in_use}
      else
        Repo.delete(category)
      end
    end
  end

  def create_speaker(attrs), do: %Speaker{} |> Speaker.changeset(attrs) |> Repo.insert()

  def update_speaker(id, attrs) do
    with {:ok, speaker} <- get_speaker(id) do
      speaker |> Speaker.changeset(attrs) |> Repo.update()
    end
  end

  def delete_speaker(id) do
    with {:ok, speaker} <- get_speaker(id) do
      if Repo.exists?(from sermon in Sermon, where: sermon.speaker_id == ^speaker.id) do
        {:error, :in_use}
      else
        Repo.delete(speaker)
      end
    end
  end

  defp get_catalogue_record(schema, id) do
    with {:ok, uuid} <- cast_uuid(id) do
      case Repo.get(schema, uuid) do
        nil -> {:error, :not_found}
        record -> {:ok, record}
      end
    else
      _ -> {:error, :not_found}
    end
  end

  defp catalogue_sort(params) do
    case params["sort"] do
      nil -> {:ok, "name"}
      value when value in ["name", "created_at", "updated_at"] -> {:ok, value}
      _ -> {:error, {:invalid_filter, "sort", "must be name, created_at, or updated_at"}}
    end
  end

  defp catalogue_order(params) do
    case params["order"] do
      nil -> {:ok, "asc"}
      value when value in ["asc", "desc"] -> {:ok, value}
      _ -> {:error, {:invalid_filter, "order", "must be asc or desc"}}
    end
  end

  defp order_catalogue(query, sort, order, _kind) do
    direction = if order == "desc", do: :desc, else: :asc
    sort_field = String.to_existing_atom(sort)
    order_by(query, [record], [{^direction, field(record, ^sort_field)}, asc: record.id])
  end

  defp category_slug(name) do
    slug =
      name
      |> to_string()
      |> String.trim()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/u, "-")
      |> String.trim("-")

    if slug == "", do: "category", else: slug
  end

  defp stringify_keys(attrs) when is_map(attrs),
    do: Map.new(attrs, fn {key, value} -> {to_string(key), value} end)

  defp stringify_keys(attrs), do: attrs

  defp publication_status_filter(params, %{is_admin: true}) do
    case Map.fetch(params, "status") do
      :error ->
        {:ok, nil}

      {:ok, status} when status in ["published", "draft", "scheduled"] ->
        {:ok, status}

      {:ok, _status} ->
        {:error, {:invalid_filter, "status", "must be one of published, draft, or scheduled"}}
    end
  end

  defp publication_status_filter(params, _user) do
    if Map.has_key?(params, "status") do
      {:error, {:invalid_filter, "status", "can only be used by administrators"}}
    else
      {:ok, nil}
    end
  end

  defp maybe_filter_publication_status(query, nil), do: query

  defp maybe_filter_publication_status(query, "draft") do
    where(query, [sermon], is_nil(sermon.published_at))
  end

  defp maybe_filter_publication_status(query, "scheduled") do
    now = DateTime.utc_now()
    where(query, [sermon], sermon.published_at > ^now)
  end

  defp maybe_filter_publication_status(query, "published") do
    now = DateTime.utc_now()
    where(query, [sermon], not is_nil(sermon.published_at) and sermon.published_at <= ^now)
  end

  defp sermon_filters(params) do
    with {:ok, search} <- optional_string(params, "search"),
         {:ok, language} <- optional_string(params, "language"),
         {:ok, category_id} <- optional_uuid(params, "category_id"),
         {:ok, speaker_id} <- optional_uuid(params, "speaker_id"),
         {:ok, sort} <- sort_option(params),
         {:ok, search_in} <- search_fields(params["search_in"]),
         {:ok, scripture} <- scripture_filter(params["scripture"]) do
      {:ok,
       %{
         search: search,
         search_in: search_in,
         category_id: category_id,
         speaker_id: speaker_id,
         scripture: scripture,
         language: language,
         sort: sort
       }}
    end
  end

  defp apply_sermon_filters(query, filters) do
    query
    |> maybe_search_sermons(filters.search, filters.search_in)
    |> maybe_filter_category(filters.category_id)
    |> maybe_filter_speaker(filters.speaker_id)
    |> maybe_filter_scripture(filters.scripture)
    |> maybe_filter_language(filters.language)
  end

  defp maybe_search_sermons(query, nil, _search_in), do: query

  defp maybe_search_sermons(query, search, search_in) do
    pattern = "%#{search}%"

    search_condition =
      Enum.reduce(search_in, dynamic(false), fn
        "title", condition ->
          dynamic(
            [sermon],
            ^condition or ilike(sermon.title, ^pattern)
          )

        "description", condition ->
          dynamic(
            [sermon],
            ^condition or ilike(sermon.description, ^pattern)
          )
      end)

    where(query, ^search_condition)
  end

  defp search_fields(value) when is_list(value) do
    fields =
      value
      |> Enum.filter(&(&1 in ["title", "description"]))
      |> Enum.uniq()

    fields = if fields == [], do: ["title", "description"], else: fields
    {:ok, fields}
  end

  defp search_fields(_value), do: {:ok, ["title", "description"]}

  defp maybe_filter_category(query, nil), do: query

  defp maybe_filter_category(query, category_id) do
    query
    |> join(:inner, [sermon], category in assoc(sermon, :categories))
    |> where([_sermon, category], category.id == ^category_id)
  end

  defp maybe_filter_speaker(query, nil), do: query

  defp maybe_filter_speaker(query, speaker_id),
    do: where(query, [sermon], sermon.speaker_id == ^speaker_id)

  defp maybe_filter_scripture(query, nil), do: query

  defp maybe_filter_scripture(query, scripture_filter) do
    scripture_query =
      from scripture in Scripture,
        join: association in "sermon_scriptures",
        on: type(field(association, :scripture_id), :binary_id) == scripture.id,
        where: type(field(association, :sermon_id), :binary_id) == parent_as(:sermon).id

    scripture_query =
      scripture_query
      |> where(
        [scripture],
        fragment("lower(?) = lower(?)", scripture.book, ^scripture_filter.book)
      )
      |> maybe_filter_scripture_chapter(scripture_filter.chapter)
      |> maybe_filter_scripture_verses(scripture_filter.start_verse, scripture_filter.end_verse)

    where(query, [sermon: _sermon], exists(subquery(scripture_query)))
  end

  defp maybe_filter_scripture_chapter(query, nil), do: query

  defp maybe_filter_scripture_chapter(query, chapter) do
    where(query, [scripture], scripture.chapter == ^chapter)
  end

  defp maybe_filter_scripture_verses(query, nil, nil), do: query

  defp maybe_filter_scripture_verses(query, start_verse, end_verse) do
    where(
      query,
      [scripture],
      scripture.start_verse <= ^end_verse and scripture.end_verse >= ^start_verse
    )
  end

  defp scripture_filter(nil), do: {:ok, nil}

  defp scripture_filter(value) when is_binary(value) do
    value = String.trim(value)

    cond do
      value == "" ->
        {:ok, nil}

      Regex.match?(~r/^[^0-9:]+$/, value) ->
        {:ok, %{book: value, chapter: nil, start_verse: nil, end_verse: nil}}

      true ->
        case Regex.named_captures(
               ~r/^(?<book>[^0-9:]+?)\s+(?<chapter>\d+)(?::(?<start_verse>\d+)(?:\s*-\s*(?<end_verse>\d+))?)?$/,
               value
             ) do
          %{"book" => book, "chapter" => chapter} = captures ->
            parse_scripture_parts(
              book,
              chapter,
              empty_to_nil(captures["start_verse"]),
              empty_to_nil(captures["end_verse"])
            )

          _ ->
            {:error,
             {:invalid_filter, "scripture",
              "must be a book, chapter, verse, or verse range, e.g. Romans, Romans 8, Romans 8:28, or Romans 8:28-30"}}
        end
    end
  end

  defp scripture_filter(_value) do
    {:error,
     {:invalid_filter, "scripture", "must be a string such as Romans 8:28 or Romans 8:28-30"}}
  end

  defp parse_scripture_parts(book, chapter, start_verse, end_verse) do
    with true <- String.trim(book) != "",
         {chapter, ""} <- Integer.parse(chapter),
         true <- chapter > 0,
         {:ok, start_verse} <- optional_positive_integer(start_verse),
         {:ok, end_verse} <- optional_positive_integer(end_verse),
         true <- is_nil(end_verse) or not is_nil(start_verse),
         true <- is_nil(end_verse) or end_verse >= start_verse do
      {:ok,
       %{
         book: String.trim(book),
         chapter: chapter,
         start_verse: start_verse,
         end_verse: end_verse || start_verse
       }
       |> then(fn filter ->
         if is_nil(start_verse), do: %{filter | end_verse: nil}, else: filter
       end)}
    else
      _ ->
        {:error,
         {:invalid_filter, "scripture",
          "chapter and verse numbers must be positive, and the ending verse must not be earlier than the starting verse"}}
    end
  end

  defp optional_positive_integer(nil), do: {:ok, nil}

  defp optional_positive_integer(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _ -> {:error, :invalid_integer}
    end
  end

  defp empty_to_nil(nil), do: nil
  defp empty_to_nil(""), do: nil
  defp empty_to_nil(value), do: value

  defp maybe_filter_language(query, nil), do: query

  defp maybe_filter_language(query, language) do
    where(query, [sermon], ilike(sermon.language, ^"%#{language}%"))
  end

  defp order_sermons(query, "oldest") do
    order_by(query, [sermon], asc: sermon.published_at, asc: sermon.id)
  end

  defp order_sermons(query, _sort) do
    order_by(query, [sermon], desc: sermon.published_at, desc: sermon.id)
  end

  defp count_entries(query) do
    Repo.aggregate(query, :count, :id)
  end

  defp apply_name_search(query, nil), do: query

  defp apply_name_search(query, search) do
    where(query, [record], ilike(record.name, ^"%#{search}%"))
  end

  defp pagination(params) do
    with {:ok, page} <- positive_integer(params["page"], "page", 1),
         {:ok, limit} <- positive_integer(params["limit"], "limit", @default_limit) do
      if limit <= @max_limit do
        {:ok, %{page: page, limit: limit}}
      else
        {:error, {:invalid_pagination, "limit", "must be between 1 and #{@max_limit}"}}
      end
    end
  end

  defp positive_integer(nil, _field, default), do: {:ok, default}

  defp positive_integer(value, _field, _default) when is_integer(value) and value > 0,
    do: {:ok, value}

  defp positive_integer(value, field, _default) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _ -> {:error, {:invalid_pagination, field, "must be a positive integer"}}
    end
  end

  defp positive_integer(_value, field, _default),
    do: {:error, {:invalid_pagination, field, "must be a positive integer"}}

  defp optional_uuid(params, key) do
    case params[key] do
      nil ->
        {:ok, nil}

      value when is_binary(value) ->
        case Ecto.UUID.cast(value) do
          {:ok, uuid} -> {:ok, uuid}
          :error -> {:error, {:invalid_filter, key, "must be a valid UUID"}}
        end

      _ ->
        {:error, {:invalid_filter, key, "must be a valid UUID"}}
    end
  end

  defp sort_option(params) do
    case params["sort"] do
      nil -> {:ok, "newest"}
      sort when sort in ["newest", "oldest"] -> {:ok, sort}
      _ -> {:error, {:invalid_filter, "sort", "must be either newest or oldest"}}
    end
  end

  defp optional_string(params, key) do
    case params[key] do
      nil ->
        {:ok, nil}

      value when is_binary(value) ->
        case String.trim(value) do
          "" -> {:ok, nil}
          normalized -> {:ok, normalized}
        end

      _ ->
        {:error, {:invalid_filter, key, "must be a string"}}
    end
  end

  defp pagination_meta(pagination, total_entries) do
    %{
      page: pagination.page,
      limit: pagination.limit,
      total_entries: total_entries,
      total_pages: ceil(total_entries / pagination.limit),
      hasNextPage: pagination.page < ceil(total_entries / pagination.limit),
      hasPrevPage: pagination.page > 1 and total_entries > 0
    }
  end
end
