defmodule GodsWheel.Sermons.PlaybackAnalyticsBuffer do
  use GenServer
  require Logger

  alias GodsWheel.Admin.Dashboard
  alias GodsWheel.Redis

  @default_flush_interval_ms 60_000
  @key_prefix "godswheel:playback_analytics:"
  @claim_script """
  if redis.call('SET', KEYS[2], ARGV[1], 'NX', 'PX', ARGV[2]) then
    if redis.call('EXISTS', KEYS[1]) == 1 then
      redis.call('RENAME', KEYS[1], KEYS[3])
      return 1
    end
    redis.call('DEL', KEYS[2])
  end
  return 0
  """
  @release_script """
  if redis.call('GET', KEYS[1]) == ARGV[1] then
    return redis.call('DEL', KEYS[1])
  end
  return 0
  """
  @restore_script """
  local values = redis.call('LRANGE', KEYS[1], 0, -1)
  for i = 1, #values do redis.call('RPUSH', KEYS[2], values[i]) end
  redis.call('DEL', KEYS[1])
  if redis.call('GET', KEYS[3]) == ARGV[1] then redis.call('DEL', KEYS[3]) end
  return #values
  """

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def put(user_id, sermon_id, intervals) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         {:ok, intervals} <- validate_intervals(intervals) do
      if intervals == [] do
        {:ok, :buffered}
      else
        key = session_key(user_id, sermon_id)
        commands = Enum.map(intervals, fn interval -> ["RPUSH", key, Jason.encode!(interval)] end)
        case Redis.pipeline(commands) do
          {:ok, _} -> {:ok, :buffered}
          {:error, reason} -> {:error, {:redis_unavailable, reason}}
        end
      end
    else
      _ -> {:error, :invalid_playback_session}
    end
  end

  def flush_session(user_id, sermon_id) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id) do
      flush_key(user_id, sermon_id)
    else
      _ -> {:error, :invalid_playback_session}
    end
  end

  @impl true
  def init(opts) do
    interval = Keyword.get(opts, :flush_interval_ms,
      Application.get_env(:godswheel, :sermon_playback_analytics_flush_interval_ms, @default_flush_interval_ms))
    schedule_flush(interval)
    {:ok, %{flush_interval_ms: interval}}
  end

  @impl true
  def handle_info(:flush, state) do
    flush_all()
    schedule_flush(state.flush_interval_ms)
    {:noreply, state}
  end

  defp flush_all, do: scan_and_flush("0")

  defp scan_and_flush(cursor) do
    case Redis.command(["SCAN", cursor, "MATCH", @key_prefix <> "*", "COUNT", "100"]) do
      {:ok, [next_cursor, keys]} ->
        keys
        |> Enum.reject(&(String.contains?(&1, ":lock") or String.contains?(&1, ":processing:")))
        |> Enum.each(fn key ->
          case String.split(key, ":") do
            ["godswheel", "playback_analytics", user_id, sermon_id] -> flush_key(user_id, sermon_id)
            _ -> :ok
          end
        end)

        if next_cursor != "0", do: scan_and_flush(next_cursor)

      {:error, reason} -> Logger.error("Could not scan playback analytics in Redis: #{inspect(reason)}")
      _ -> :ok
    end
  end

  defp flush_key(user_id, sermon_id) do
    key = session_key(user_id, sermon_id)
    lock = key <> ":lock"
    snapshot = key <> ":processing:" <> Ecto.UUID.generate()
    token = Ecto.UUID.generate()

    case Redis.command(["EVAL", @claim_script, "3", key, lock, snapshot, token, "120000"]) do
      {:ok, 1} -> process_snapshot(user_id, sermon_id, lock, snapshot, token)
      {:ok, 0} -> {:error, :not_found}
      {:error, reason} -> {:error, {:redis_unavailable, reason}}
      other -> {:error, {:unexpected_redis_response, other}}
    end
  end

  defp process_snapshot(user_id, sermon_id, lock, snapshot, token) do
    result = with {:ok, encoded} when is_list(encoded) <- Redis.command(["LRANGE", snapshot, "0", "-1"]),
                  intervals <- Enum.map(encoded, fn value -> {:ok, interval} = Jason.decode(value); interval end),
                  {:ok, session} <- persist(user_id, sermon_id, merge_intervals(intervals)),
                  {:ok, _} <- Redis.command(["DEL", snapshot]) do
      {:ok, session}
    else
      error ->
        Logger.error("Failed to flush playback analytics for #{user_id}/#{sermon_id}: #{inspect(error)}")
        Redis.command(["EVAL", @restore_script, "3", snapshot, session_key(user_id, sermon_id), lock, token])
        {:error, error}
    end

    Redis.command(["EVAL", @release_script, "1", lock, token])
    result
  rescue
    error ->
      Redis.command(["EVAL", @restore_script, "3", snapshot, session_key(user_id, sermon_id), lock, token])
      {:error, error}
  end

  defp persist(_user_id, _sermon_id, []), do: {:ok, nil}
  defp persist(user_id, sermon_id, intervals), do: Dashboard.record_playback_session(user_id, sermon_id, intervals)

  defp session_key(user_id, sermon_id), do: @key_prefix <> user_id <> ":" <> sermon_id

  defp validate_intervals(intervals) when is_list(intervals) do
    Enum.reduce_while(intervals, {:ok, []}, fn
      [start_seconds, end_seconds], {:ok, acc}
      when is_integer(start_seconds) and is_integer(end_seconds) and start_seconds >= 0 and end_seconds > start_seconds ->
        {:cont, {:ok, [[start_seconds, end_seconds] | acc]}}
      _, _ -> {:halt, {:error, :invalid_playback_session}}
    end)
    |> case do
      {:ok, parsed} -> {:ok, Enum.reverse(parsed)}
      error -> error
    end
  end
  defp validate_intervals(_), do: {:error, :invalid_playback_session}

  defp merge_intervals(intervals) do
    intervals
    |> Enum.sort_by(&hd/1)
    |> Enum.reduce([], fn
      interval, [] -> [interval]
      [start_seconds, end_seconds], [[previous_start, previous_end] | rest] when start_seconds <= previous_end ->
        [[previous_start, max(previous_end, end_seconds)] | rest]
      interval, acc -> [interval | acc]
    end)
    |> Enum.reverse()
  end

  defp cast_uuid(value) when is_binary(value), do: Ecto.UUID.cast(value)
  defp cast_uuid(_), do: :error
  defp schedule_flush(interval), do: Process.send_after(self(), :flush, interval)
end
