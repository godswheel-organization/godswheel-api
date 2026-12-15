defmodule GodsWheel.Sermons.ProgressBuffer do
  use GenServer
  require Logger

  alias GodsWheel.Redis
  alias GodsWheel.Repo
  alias GodsWheel.Sermons.SermonProgress
  import Ecto.Query

  @default_flush_interval_ms 200_000
  @pending_key "godswheel:sermon_progress:pending"

  @put_script """
  local current = redis.call('HGET', KEYS[1], ARGV[1])
  if current then
    local decoded = cjson.decode(current)
    if tonumber(decoded.position_updated_at) > tonumber(ARGV[2]) then
      return current
    end
  end
  redis.call('HSET', KEYS[1], ARGV[1], ARGV[3])
  return ARGV[3]
  """

  @claim_script """
  if redis.call('EXISTS', KEYS[1]) == 1 then
    redis.call('RENAME', KEYS[1], KEYS[2])
    return 1
  end
  return 0
  """

  @restore_script """
  local snapshot = redis.call('HGETALL', KEYS[1])
  for i = 1, #snapshot, 2 do
    local current = redis.call('HGET', KEYS[2], snapshot[i])
    if not current then
      redis.call('HSET', KEYS[2], snapshot[i], snapshot[i + 1])
    else
      local old = cjson.decode(snapshot[i + 1])
      local new = cjson.decode(current)
      if tonumber(old.position_updated_at) > tonumber(new.position_updated_at) then
        redis.call('HSET', KEYS[2], snapshot[i], snapshot[i + 1])
      end
    end
  end
  return redis.call('DEL', KEYS[1])
  """
  @snapshot_prefix @pending_key <> ":flush:"

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def put(user_id, sermon_id, position_seconds) do
    now = DateTime.utc_now()

    entry = %{
      id: Ecto.UUID.generate(),
      user_id: user_id,
      sermon_id: sermon_id,
      position_seconds: position_seconds,
      position_updated_at: DateTime.to_unix(now, :microsecond),
      inserted_at: DateTime.to_iso8601(now),
      updated_at: DateTime.to_iso8601(now)
    }

    field = "#{user_id}:#{sermon_id}"
    encoded = Jason.encode!(entry)

    case redis_put(field, entry, encoded) do
      :ok ->
        {:ok, progress_struct(entry, now)}

      {:error, redis_reason} ->
        case persist_entry(entry) do
          {:ok, _count} ->
            Logger.warning(
              "Redis unavailable; persisted sermon progress directly to PostgreSQL for #{user_id}/#{sermon_id}"
            )

            {:ok, progress_struct(entry, now)}

          {:error, db_reason} ->
            {:error, {:persistence_unavailable, %{redis: redis_reason, postgres: db_reason}}}
        end
    end
  rescue
    error ->
      {:error, {:persistence_unavailable, %{redis: error, postgres: :not_attempted}}}
  end

  @impl true
  def init(opts) do
    interval =
      Keyword.get(
        opts,
        :flush_interval_ms,
        Application.get_env(
          :godswheel,
          :sermon_progress_flush_interval_ms,
          @default_flush_interval_ms
        )
      )

    schedule_flush(interval)
    {:ok, %{flush_interval_ms: interval}}
  end

  @impl true
  def handle_info(:flush, state) do
    flush_buffer()
    schedule_flush(state.flush_interval_ms)
    {:noreply, state}
  end

  defp flush_buffer do
    recover_orphaned_snapshots()

    snapshot = @snapshot_prefix <> Ecto.UUID.generate()

    case Redis.command(["EVAL", @claim_script, "2", @pending_key, snapshot]) do
      {:ok, 1} ->
        flush_snapshot(snapshot)

      {:ok, 0} ->
        :ok

      {:error, reason} ->
        Logger.error("Could not claim sermon progress from Redis: #{inspect(reason)}")

      other ->
        Logger.error(
          "Unexpected Redis response while claiming sermon progress: #{inspect(other)}"
        )
    end
  rescue
    error ->
      Logger.error(
        "Unexpected error while flushing sermon progress: #{Exception.format(:error, error, __STACKTRACE__)}"
      )

      :error
  catch
    kind, reason ->
      Logger.error("Unexpected #{kind} while flushing sermon progress: #{inspect(reason)}")
      :error
  end

  defp recover_orphaned_snapshots, do: scan_snapshots("0")

  defp scan_snapshots(cursor) do
    case Redis.command(["SCAN", cursor, "MATCH", @snapshot_prefix <> "*", "COUNT", "100"]) do
      {:ok, [next_cursor, snapshots]} ->
        Enum.each(snapshots, &restore_snapshot/1)
        if next_cursor != "0", do: scan_snapshots(next_cursor)

      {:error, reason} ->
        Logger.error("Could not scan sermon progress snapshots in Redis: #{inspect(reason)}")

      other ->
        Logger.error(
          "Unexpected Redis response while scanning sermon progress snapshots: #{inspect(other)}"
        )
    end
  end

  defp flush_snapshot(snapshot) do
    with {:ok, entries} when is_list(entries) <- Redis.command(["HVALS", snapshot]),
         {:ok, _} <- insert_entries(entries),
         {:ok, _} <- Redis.command(["DEL", snapshot]) do
      :ok
    else
      error ->
        Logger.error("Failed to flush sermon progress snapshot: #{inspect(error)}")
        restore_snapshot(snapshot)
        :error
    end
  rescue
    error ->
      Logger.error(
        "Exception while flushing sermon progress snapshot: #{Exception.format(:error, error, __STACKTRACE__)}"
      )

      restore_snapshot(snapshot)
      :error
  catch
    kind, reason ->
      Logger.error("Caught #{kind} while flushing sermon progress snapshot: #{inspect(reason)}")
      restore_snapshot(snapshot)
      :error
  end

  defp restore_snapshot(snapshot) do
    case Redis.command(["EVAL", @restore_script, "2", snapshot, @pending_key]) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        Logger.error("Could not restore sermon progress snapshot #{snapshot}: #{inspect(reason)}")
        :error
    end
  end

  defp redis_put(field, entry, encoded) do
    case Redis.command([
           "EVAL",
           @put_script,
           "1",
           @pending_key,
           field,
           Integer.to_string(entry.position_updated_at),
           encoded
         ]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    error -> {:error, error}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp progress_struct(entry, now) do
    %SermonProgress{
      user_id: entry.user_id,
      sermon_id: entry.sermon_id,
      position_seconds: entry.position_seconds,
      position_updated_at: now,
      inserted_at: now,
      updated_at: now
    }
  end

  defp persist_entry(entry) do
    conflict_query =
      from progress in SermonProgress,
        update: [
          set: [
            position_seconds: fragment("EXCLUDED.position_seconds"),
            position_updated_at: fragment("EXCLUDED.position_updated_at"),
            updated_at: fragment("EXCLUDED.updated_at")
          ]
        ],
        where: fragment("EXCLUDED.position_updated_at >= ?", progress.position_updated_at)

    count =
      Repo.insert_all(SermonProgress, [entry_to_db(entry)],
        on_conflict: conflict_query,
        conflict_target: [:user_id, :sermon_id]
      )

    {:ok, count}
  rescue
    error -> {:error, error}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp entry_to_db(entry) do
    %{
      id: entry_value(entry, :id),
      user_id: entry_value(entry, :user_id),
      sermon_id: entry_value(entry, :sermon_id),
      position_seconds: entry_value(entry, :position_seconds),
      position_updated_at:
        entry_value(entry, :position_updated_at)
        |> DateTime.from_unix!(:microsecond),
      inserted_at:
        entry_value(entry, :inserted_at)
        |> DateTime.from_iso8601()
        |> elem(1),
      updated_at:
        entry_value(entry, :updated_at)
        |> DateTime.from_iso8601()
        |> elem(1)
    }
  end

  # Redis JSON decoding returns string keys, while the direct PostgreSQL
  # fallback passes an atom-keyed map. Read the known fields in either form.
  defp entry_value(entry, key) do
    case Map.fetch(entry, key) do
      {:ok, value} -> value
      :error -> Map.fetch!(entry, Atom.to_string(key))
    end
  end

  defp insert_entries([]), do: {:ok, 0}

  defp insert_entries(encoded_entries) do
    entries =
      Enum.map(encoded_entries, fn encoded ->
        {:ok, entry} = Jason.decode(encoded)
        entry_to_db(entry)
      end)

    conflict_query =
      from progress in SermonProgress,
        update: [
          set: [
            position_seconds: fragment("EXCLUDED.position_seconds"),
            position_updated_at: fragment("EXCLUDED.position_updated_at"),
            updated_at: fragment("EXCLUDED.updated_at")
          ]
        ],
        where: fragment("EXCLUDED.position_updated_at >= ?", progress.position_updated_at)

    {:ok,
     Repo.insert_all(SermonProgress, entries,
       on_conflict: conflict_query,
       conflict_target: [:user_id, :sermon_id]
     )}
  end

  defp schedule_flush(interval), do: Process.send_after(self(), :flush, interval)
end
