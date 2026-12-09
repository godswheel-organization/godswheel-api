defmodule GodsWheel.Sermons.PlaybackAnalyticsBuffer do
  use GenServer

  require Logger

  alias GodsWheel.Admin.Dashboard

  @default_flush_interval_ms 60_000
  @default_journal_path "data/playback_analytics.journal"

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def put(user_id, sermon_id, intervals) do
    GenServer.call(__MODULE__, {:put, user_id, sermon_id, intervals})
  end

  def flush_session(user_id, sermon_id) do
    GenServer.call(__MODULE__, {:flush_session, user_id, sermon_id}, :infinity)
  end

  @impl true
  def init(opts) do
    interval =
      Keyword.get(
        opts,
        :flush_interval_ms,
        Application.get_env(
          :godswheel,
          :sermon_playback_analytics_flush_interval_ms,
          @default_flush_interval_ms
        )
      )

    journal_path =
      Keyword.get(
        opts,
        :journal_path,
        Application.get_env(
          :godswheel,
          :sermon_playback_analytics_journal_path,
          @default_journal_path
        )
      )

    with :ok <- ensure_journal_directory(journal_path),
         {:ok, buffer} <- read_journal(journal_path) do
      schedule_flush(interval)

      {:ok,
       %{
         buffer: buffer,
         flush_interval_ms: interval,
         journal_path: journal_path
       }}
    else
      {:error, reason} ->
        Logger.error("Could not initialize playback analytics journal: #{inspect(reason)}")
        {:stop, {:journal_initialization_failed, reason}}
    end
  end

  @impl true
  def handle_call({:put, user_id, sermon_id, intervals}, _from, state) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         {:ok, intervals} <- validate_intervals(intervals) do
      key = {user_id, sermon_id}

      buffer =
        Map.update(
          state.buffer,
          key,
          %{user_id: user_id, sermon_id: sermon_id, intervals: intervals},
          fn entry ->
            %{entry | intervals: merge_intervals(entry.intervals ++ intervals)}
          end
        )

      case persist_journal(state.journal_path, buffer) do
        :ok ->
          {:reply, {:ok, :buffered}, %{state | buffer: buffer}}

        {:error, reason} ->
          Logger.error("Could not persist playback analytics journal: #{inspect(reason)}")
          {:reply, {:error, :journal_write_failed}, state}
      end
    else
      _ -> {:reply, {:error, :invalid_playback_session}, state}
    end
  end

  def handle_call({:flush_session, user_id, sermon_id}, _from, state) do
    key = {user_id, sermon_id}
    entry = Map.get(state.buffer, key)

    case flush_entry(entry) do
      {:ok, session} ->
        buffer = Map.delete(state.buffer, key)

        case persist_journal(state.journal_path, buffer) do
          :ok ->
            {:reply, {:ok, session}, %{state | buffer: buffer}}

          {:error, reason} ->
            Logger.error(
              "Could not update playback analytics journal after flush: #{inspect(reason)}"
            )

            {:reply, {:error, :journal_write_failed}, state}
        end

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_info(:flush, state) do
    state = flush_buffer(state)
    schedule_flush(state.flush_interval_ms)
    {:noreply, state}
  end

  @impl true
  def terminate(_reason, state) do
    state = flush_buffer(state)
    persist_journal(state.journal_path, state.buffer)
    :ok
  end

  defp flush_buffer(%{buffer: buffer} = state) when map_size(buffer) == 0, do: state

  defp flush_buffer(state) do
    Enum.reduce(
      Map.keys(state.buffer),
      state,
      fn key, acc ->
        entry = Map.get(acc.buffer, key)

        case flush_entry(entry) do
          {:ok, _session} ->
            buffer = Map.delete(acc.buffer, key)

            case persist_journal(acc.journal_path, buffer) do
              :ok ->
                %{acc | buffer: buffer}

              {:error, reason} ->
                Logger.error(
                  "Could not update playback analytics journal after flushing #{inspect(key)}: #{inspect(reason)}"
                )

                acc
            end

          {:error, reason} ->
            Logger.error("Failed to flush playback analytics #{inspect(key)}: #{inspect(reason)}")
            acc
        end
      end
    )
  end

  defp flush_entry(nil), do: {:ok, nil}

  defp flush_entry(entry) do
    case Dashboard.record_playback_session(entry.user_id, entry.sermon_id, entry.intervals) do
      {:ok, session} -> {:ok, session}
      {:error, reason} -> {:error, reason}
    end
  rescue
    error -> {:error, error}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp ensure_journal_directory(path) do
    directory = Path.dirname(path)

    with :ok <- File.mkdir_p(directory),
         :ok <- verify_directory_writable(directory) do
      :ok
    end
  end

  defp verify_directory_writable(directory) do
    probe_path =
      Path.join(
        directory,
        ".playback-analytics-write-check-#{System.unique_integer([:positive])}"
      )

    renamed_path = probe_path <> ".renamed"

    result =
      with :ok <- File.write(probe_path, <<>>, [:exclusive]),
           :ok <- File.rename(probe_path, renamed_path),
           :ok <- File.rm(renamed_path) do
        :ok
      end

    if result == :ok do
      :ok
    else
      File.rm(probe_path)
      File.rm(renamed_path)
      {:error, {:journal_directory_not_writable, result}}
    end
  end

  defp read_journal(path) do
    case File.chmod(path, 0o600) do
      :ok -> read_journal_contents(path)
      {:error, :enoent} -> {:ok, %{}}
      {:error, reason} -> {:error, {:journal_file_permissions, reason}}
    end
  end

  defp read_journal_contents(path) do
    case File.read(path) do
      {:ok, contents} ->
        try do
          case :erlang.binary_to_term(contents, [:safe]) do
            buffer when is_map(buffer) -> {:ok, buffer}
            _ -> {:error, :invalid_journal_format}
          end
        rescue
          ArgumentError -> {:error, :invalid_journal_format}
        end

      {:error, :enoent} ->
        {:ok, %{}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp persist_journal(path, buffer) do
    temporary_path = path <> ".tmp"
    contents = :erlang.term_to_binary(buffer, [:compressed])

    result =
      case :file.open(String.to_charlist(temporary_path), [:write, :binary, :raw]) do
        {:ok, file} ->
          write_result =
            with :ok <- File.chmod(temporary_path, 0o600),
                 :ok <- :file.write(file, contents),
                 :ok <- :file.sync(file) do
              :ok
            end

          close_result = :file.close(file)

          with :ok <- write_result,
               :ok <- close_result,
               :ok <- File.rename(temporary_path, path) do
            :ok
          end

        {:error, reason} ->
          {:error, reason}
      end

    if result != :ok, do: File.rm(temporary_path)
    result
  end

  defp validate_intervals(intervals) when is_list(intervals) do
    Enum.reduce_while(intervals, {:ok, []}, fn
      [start_seconds, end_seconds], {:ok, acc}
      when is_integer(start_seconds) and is_integer(end_seconds) and
             start_seconds >= 0 and end_seconds > start_seconds ->
        {:cont, {:ok, [[start_seconds, end_seconds] | acc]}}

      _, _ ->
        {:halt, {:error, :invalid_playback_session}}
    end)
    |> case do
      {:ok, parsed} -> {:ok, merge_intervals(Enum.reverse(parsed))}
      error -> error
    end
  end

  defp validate_intervals(_), do: {:error, :invalid_playback_session}

  defp merge_intervals(intervals) do
    intervals
    |> Enum.sort_by(&hd/1)
    |> Enum.reduce([], fn
      interval, [] ->
        [interval]

      [start_seconds, end_seconds], [[previous_start, previous_end] | rest]
      when start_seconds <= previous_end ->
        [[previous_start, max(previous_end, end_seconds)] | rest]

      interval, acc ->
        [interval | acc]
    end)
    |> Enum.reverse()
  end

  defp cast_uuid(value) when is_binary(value), do: Ecto.UUID.cast(value)
  defp cast_uuid(_value), do: :error

  defp schedule_flush(interval), do: Process.send_after(self(), :flush, interval)
end
