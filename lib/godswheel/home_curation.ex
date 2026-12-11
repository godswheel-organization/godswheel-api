defmodule GodsWheel.HomeCuration do
  import Ecto.Query, warn: false

  alias GodsWheel.Repo
  alias GodsWheel.HomeCuration.Configuration
  alias GodsWheel.Sermons.Sermon
  alias GodsWheel.Storage

  @key "default"
  @max_listening_picks 8

  @default_config %{
    "lead_sermon" => %{"mode" => "newest", "sermon_id" => nil, "show_until" => nil},
    "listening_picks" => [],
    "verses" => []
  }

  def get_admin_configuration do
    configuration = get_or_create_configuration()

    {:ok,
     %{
       draft: present_config(configuration.draft_config),
       published: present_config(configuration.published_config),
       has_unpublished_changes:
         configuration.draft_config != configuration.published_config,
       published_at: configuration.published_at,
       published_by_id: configuration.published_by_id,
       lock_version: configuration.lock_version
     }}
  end

  def save_draft(config, expected_version) when is_map(config) do
    with {:ok, normalized} <- validate_config(config),
         :ok <- validate_referenced_sermons(normalized) do
      update_configuration(expected_version, fn configuration ->
        %{configuration | draft_config: normalized, lock_version: configuration.lock_version + 1}
      end)
    end
  end

  def save_draft(_config, _expected_version),
    do: {:error, {:validation_errors, %{"config" => ["must be an object"]}}}

  def publish(admin_id, expected_version)
      when is_integer(expected_version) and expected_version > 0 do
    get_or_create_configuration()

    Repo.transaction(fn ->
      configuration =
        Repo.one(
          from configuration in Configuration,
            where: configuration.key == ^@key,
            lock: "FOR UPDATE"
        ) || Repo.rollback(:not_found)

      if configuration.lock_version != expected_version do
        Repo.rollback(:stale)
      end

      case validate_referenced_sermons(configuration.draft_config) do
        :ok -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end

      configuration
      |> Configuration.changeset(%{
        published_config: configuration.draft_config,
        published_at: DateTime.utc_now() |> DateTime.truncate(:microsecond),
        published_by_id: admin_id,
        lock_version: configuration.lock_version + 1
      })
      |> Repo.update()
      |> case do
        {:ok, updated} -> updated
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, configuration} -> {:ok, configuration}
      {:error, reason} -> {:error, reason}
    end
  end

  def publish(_admin_id, _expected_version),
    do: {:error, {:validation_errors, %{"lock_version" => ["must be a positive integer"]}}}

  def discard(expected_version) do
    update_configuration(expected_version, fn configuration ->
      %{
        configuration
        | draft_config: configuration.published_config,
          lock_version: configuration.lock_version + 1
      }
    end)
  end

  def get_published_home do
    configuration = get_or_create_configuration()
    config = configuration.published_config
    today = Date.utc_today()

    {:ok,
     %{
       lead_sermon: resolve_lead_sermon(config["lead_sermon"], today),
       listening_picks: resolve_listening_picks(config["listening_picks"]),
       verse_of_day: Enum.find(config["verses"] || [], &(&1["date"] == Date.to_iso8601(today))),
       published_at: configuration.published_at
     }}
  end

  defp get_or_create_configuration do
    %Configuration{key: @key}
    |> Configuration.changeset(%{
      draft_config: @default_config,
      published_config: @default_config,
      lock_version: 1
    })
    |> Repo.insert(on_conflict: :nothing, conflict_target: [:key])

    Repo.get!(Configuration, @key)
  end

  defp update_configuration(expected_version, update_fun)
       when is_integer(expected_version) and expected_version > 0 do
    get_or_create_configuration()

    Repo.transaction(fn ->
      configuration =
        Repo.one(
          from configuration in Configuration,
            where: configuration.key == ^@key,
            lock: "FOR UPDATE"
        ) || Repo.rollback(:not_found)

      if configuration.lock_version != expected_version do
        Repo.rollback(:stale)
      end

      updated_configuration = update_fun.(configuration)

      configuration
      |> Configuration.changeset(%{
        draft_config: updated_configuration.draft_config,
        published_config: updated_configuration.published_config,
        published_at: updated_configuration.published_at,
        published_by_id: updated_configuration.published_by_id,
        lock_version: updated_configuration.lock_version
      })
      |> Repo.update()
      |> case do
        {:ok, updated} -> updated
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, configuration} -> {:ok, configuration}
      {:error, reason} -> {:error, reason}
    end
  end

  defp update_configuration(_expected_version, _update_fun),
    do: {:error, {:validation_errors, %{"lock_version" => ["must be a positive integer"]}}}

  defp validate_config(config) do
    fields =
      %{}
      |> validate_lead_sermon(Map.get(config, "lead_sermon"))
      |> validate_listening_picks(Map.get(config, "listening_picks"))
      |> validate_verses(Map.get(config, "verses"))

    if map_size(fields) == 0 do
      {:ok,
       %{
         "lead_sermon" => normalize_lead_sermon(config["lead_sermon"]),
         "listening_picks" => normalize_listening_picks(config["listening_picks"]),
         "verses" => normalize_verses(config["verses"])
       }}
    else
      {:error, {:validation_errors, fields}}
    end
  end

  defp validate_lead_sermon(fields, lead) when is_map(lead) do
    fields
    |> validate_enum(lead, "mode", "lead_sermon.mode", ["newest", "pick_one"])
    |> validate_optional_date(lead, "show_until", "lead_sermon.show_until")
    |> validate_lead_sermon_id(lead)
  end

  defp validate_lead_sermon(fields, _),
    do: put_error(fields, "lead_sermon", "is required and must be an object")

  defp validate_lead_sermon_id(fields, %{"mode" => "pick_one"} = lead) do
    case Map.get(lead, "sermon_id") do
      id when is_binary(id) ->
        if valid_uuid?(id),
          do: fields,
          else: put_error(fields, "lead_sermon.sermon_id", "must be a valid UUID")

      _ ->
        put_error(fields, "lead_sermon.sermon_id", "is required when mode is pick_one")
    end
  end

  defp validate_lead_sermon_id(fields, %{"mode" => "newest"}), do: fields
  defp validate_lead_sermon_id(fields, _), do: fields

  defp validate_listening_picks(fields, picks) when is_list(picks) do
    fields =
      if length(picks) > @max_listening_picks do
        put_error(
          fields,
          "listening_picks",
          "must contain no more than #{@max_listening_picks} sermons"
        )
      else
        fields
      end

    {fields, ids} =
      picks
      |> Enum.with_index()
      |> Enum.reduce({fields, []}, fn {pick, index}, {errors, ids} ->
        field = "listening_picks[#{index}].sermon_id"

        case pick do
          %{"sermon_id" => id} when is_binary(id) ->
            if valid_uuid?(id) do
              {errors, [id | ids]}
            else
              {put_error(errors, field, "must be a valid UUID"), ids}
            end

          _ ->
            {put_error(errors, field, "is required and must be a UUID"), ids}
        end
      end)

    if length(ids) != length(Enum.uniq(ids)) do
      put_error(fields, "listening_picks", "must not contain duplicate sermons")
    else
      fields
    end
  end

  defp validate_listening_picks(fields, _),
    do: put_error(fields, "listening_picks", "is required and must be a list")

  defp validate_verses(fields, verses) when is_list(verses) do
    {fields, dates} =
      verses
      |> Enum.with_index()
      |> Enum.reduce({fields, []}, fn {verse, index}, {errors, dates} ->
        prefix = "verses[#{index}]"

        if is_map(verse) do
          errors =
            errors
            |> validate_required_string(verse, "date", "#{prefix}.date")
            |> validate_required_string(verse, "reference", "#{prefix}.reference")
            |> validate_required_string(verse, "translation", "#{prefix}.translation")
            |> validate_required_string(verse, "text", "#{prefix}.text")

          date = Map.get(verse, "date")

          errors =
            if is_binary(date) and match?({:ok, _}, Date.from_iso8601(date)) do
              errors
            else
              put_error(errors, "#{prefix}.date", "must be a valid ISO-8601 date")
            end

          {errors, if(is_binary(date), do: [date | dates], else: dates)}
        else
          {put_error(errors, prefix, "must be an object"), dates}
        end
      end)

    if length(dates) != length(Enum.uniq(dates)) do
      put_error(fields, "verses", "must not contain duplicate dates")
    else
      fields
    end
  end

  defp validate_verses(fields, _),
    do: put_error(fields, "verses", "is required and must be a list")

  defp validate_enum(fields, attrs, key, field, allowed) do
    value = Map.get(attrs, key)

    if Enum.member?(allowed, value) do
      fields
    else
      put_error(fields, field, "must be one of: #{Enum.join(allowed, ", ")}")
    end
  end

  defp validate_optional_date(fields, attrs, key, field) do
    case Map.get(attrs, key) do
      nil -> fields
      value when is_binary(value) ->
        if match?({:ok, _}, Date.from_iso8601(value)),
          do: fields,
          else: put_error(fields, field, "must be a valid ISO-8601 date")

      _ ->
        put_error(fields, field, "must be a date or null")
    end
  end

  defp validate_required_string(fields, attrs, key, field) do
    case Map.get(attrs, key) do
      value when is_binary(value) ->
        if String.trim(value) == "", do: put_error(fields, field, "can't be blank"), else: fields

      _ ->
        put_error(fields, field, "is required and must be a string")
    end
  end

  defp normalize_lead_sermon(lead) do
    %{
      "mode" => lead["mode"],
      "sermon_id" => if(lead["mode"] == "pick_one", do: lead["sermon_id"], else: nil),
      "show_until" => lead["show_until"]
    }
  end

  defp normalize_listening_picks(picks) do
    picks
    |> Enum.with_index(1)
    |> Enum.map(fn {pick, position} ->
      %{"sermon_id" => pick["sermon_id"], "position" => position}
    end)
  end

  defp normalize_verses(verses) do
    Enum.map(verses, fn verse ->
      %{
        "date" => verse["date"],
        "reference" => String.trim(verse["reference"]),
        "translation" => String.trim(verse["translation"]),
        "text" => String.trim(verse["text"])
      }
    end)
    |> Enum.sort_by(& &1["date"])
  end

  defp validate_referenced_sermons(config) do
    ids =
      [
        get_in(config, ["lead_sermon", "sermon_id"])
        | Enum.map(config["listening_picks"] || [], & &1["sermon_id"])
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    if ids == [] do
      :ok
    else
      cast_ids = Enum.map(ids, &Ecto.UUID.cast!/1)

      found =
        Repo.all(
          from sermon in Sermon.published(),
            where: sermon.id in ^cast_ids,
            select: sermon.id
        )

      missing = cast_ids -- found

      if missing == [] do
        :ok
      else
        fields =
          Enum.reduce(missing, %{}, fn id, errors ->
            errors =
              if Ecto.UUID.cast(get_in(config, ["lead_sermon", "sermon_id"])) == {:ok, id} do
                put_error(
                  errors,
                  "lead_sermon.sermon_id",
                  "must reference an existing published sermon"
                )
              else
                errors
              end

            config["listening_picks"]
            |> Enum.with_index()
            |> Enum.reduce(errors, fn {pick, index}, pick_errors ->
              if Ecto.UUID.cast(pick["sermon_id"]) == {:ok, id} do
                put_error(
                  pick_errors,
                  "listening_picks[#{index}].sermon_id",
                  "must reference an existing published sermon"
                )
              else
                pick_errors
              end
            end)
          end)

        {:error, {:validation_errors, fields}}
      end
    end
  end

  defp present_config(config) do
    lead = config["lead_sermon"] || %{}
    lead_sermon =
      if lead["mode"] == "pick_one" and is_binary(lead["sermon_id"]) do
        fetch_sermon_summary(lead["sermon_id"])
      else
        nil
      end

    picks =
      Enum.map(config["listening_picks"] || [], fn pick ->
        Map.put(pick, "sermon", fetch_sermon_summary(pick["sermon_id"]))
      end)

    config
    |> Map.put("lead_sermon", Map.put(lead, "sermon", lead_sermon))
    |> Map.put("listening_picks", picks)
  end

  defp resolve_lead_sermon(lead, today) do
    if lead["mode"] == "pick_one" and active_lead?(lead, today) do
      fetch_published_sermon(lead["sermon_id"]) || newest_sermon()
    else
      newest_sermon()
    end
  end

  defp active_lead?(lead, today) do
    case lead["show_until"] do
      nil -> true
      date ->
        case Date.from_iso8601(date) do
          {:ok, show_until} -> Date.compare(show_until, today) != :lt
          _ -> false
        end
    end
  end

  defp resolve_listening_picks(picks) do
    Enum.map(picks || [], &fetch_published_sermon(&1["sermon_id"]))
    |> Enum.reject(&is_nil/1)
  end

  defp newest_sermon do
    Repo.one(
      from sermon in Sermon.published(),
        order_by: [desc: sermon.published_at, desc: sermon.inserted_at],
        limit: 1,
        preload: [:speaker]
    )
    |> serialize_sermon()
  end

  defp fetch_published_sermon(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} ->
        Repo.one(
          from sermon in Sermon.published(),
            where: sermon.id == ^uuid,
            preload: [:speaker]
        )
        |> serialize_sermon()

      :error ->
        nil
    end
  end

  defp fetch_published_sermon(_), do: nil

  defp fetch_sermon_summary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} ->
        Repo.one(
          from sermon in Sermon,
            where: sermon.id == ^uuid,
            preload: [:speaker]
        )
        |> serialize_sermon()

      :error ->
        nil
    end
  end

  defp serialize_sermon(nil), do: nil

  defp serialize_sermon(sermon) do
    %{
      id: sermon.id,
      title: sermon.title,
      slug: sermon.slug,
      duration_seconds: sermon.duration_seconds,
      thumbnail_url: retrieval_url(sermon.thumbnail_url),
      speaker:
        if(sermon.speaker,
          do: %{id: sermon.speaker.id, name: sermon.speaker.name},
          else: nil
        ),
      published_at: sermon.published_at
    }
  end

  defp retrieval_url(nil), do: nil

  defp retrieval_url(key) do
    case Storage.retrieval_url(key) do
      {:ok, %{url: url}} -> url
      _ -> nil
    end
  end

  defp valid_uuid?(value) when is_binary(value), do: match?({:ok, _}, Ecto.UUID.cast(value))

  defp put_error(errors, field, message),
    do: Map.update(errors, field, [message], &(&1 ++ [message]))
end
