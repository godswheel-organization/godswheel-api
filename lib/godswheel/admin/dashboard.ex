defmodule GodsWheel.Admin.Dashboard do
  import Ecto.Query, warn: false

  alias GodsWheel.Repo
  alias GodsWheel.Accounts.User
  alias GodsWheel.Sermons.{Category, Sermon, PlaybackSession}

  @minimum_play_seconds 30
  @seconds_per_minute 60
  @completion_threshold 0.90

  def overview do
    {week_start, week_end} = current_week_bounds()

    %{
      published_sermons: Repo.aggregate(Sermon.published(), :count, :id),
      categories: Repo.aggregate(Category, :count, :id),
      plays_this_week: qualifying_plays_query(week_start, week_end) |> Repo.aggregate(:count),
      new_listeners_this_week:
        Repo.aggregate(
          from(user in User,
            where: user.inserted_at >= ^week_start and user.inserted_at < ^week_end
          ),
          :count,
          :id
        )
    }
  end

  def listening_activity(params \\ %{}) do
    with {:ok, {start_at, end_at}} <- period_bounds(params["period"]) do
      sessions =
        Repo.all(
          from session in PlaybackSession,
            where: session.inserted_at >= ^start_at and session.inserted_at < ^end_at,
            select: %{
              session_id: session.session_id,
              listened_seconds: session.listened_seconds,
              completed: not is_nil(session.completed_at),
              day: fragment("date(?)", session.inserted_at)
            }
        )

      daily =
        sessions
        |> Enum.group_by(& &1.day)
        |> Enum.map(fn {day, entries} ->
          plays = Enum.count(entries, &(&1.listened_seconds >= @minimum_play_seconds))

          completed =
            Enum.count(entries, &(&1.listened_seconds >= @minimum_play_seconds and &1.completed))

          seconds = Enum.reduce(entries, 0, &(&1.listened_seconds + &2))

          %{
            date: day,
            plays: plays,
            minutes_listened: Float.round(seconds / @seconds_per_minute, 2),
            completion_rate: percentage(completed, plays)
          }
        end)
        |> Enum.sort_by(& &1.date)

      qualifying = Enum.filter(sessions, &(&1.listened_seconds >= @minimum_play_seconds))
      total_plays = length(qualifying)
      total_seconds = Enum.reduce(sessions, 0, &(&1.listened_seconds + &2))
      completed = Enum.count(qualifying, & &1.completed)

      {:ok,
       %{
         period: params["period"] || "this_week",
         metrics: %{
           total_plays: total_plays,
           total_minutes_listened: Float.round(total_seconds / @seconds_per_minute, 2),
           completion_rate: percentage(completed, total_plays)
         },
         daily_activity: daily
       }}
    end
  end

  def list_recently_published(params \\ %{}) do
    with {:ok, limit} <- positive_integer(params["limit"], 5, 100) do
      entries =
        Repo.all(
          from sermon in Sermon.published(),
            order_by: [desc: sermon.published_at, desc: sermon.id],
            limit: ^limit,
            preload: [:speaker, :categories]
        )

      {:ok, entries}
    end
  end

  @doc """
  Records actual listened audio intervals for one playback session.

  Intervals are represented as half-open ranges: [start_seconds, end_seconds).
  Overlapping and adjacent intervals are merged before unique coverage is calculated.
  """
  def record_playback_session(user_id, sermon_id, intervals) do
    with {:ok, sermon_id} <- cast_uuid(sermon_id),
         {:ok, intervals} <- validate_intervals(intervals) do
      Repo.transaction(fn ->
        sermon =
          Repo.one(
            from sermon in Sermon.published(),
              where: sermon.id == ^sermon_id,
              select: %{id: sermon.id, duration_seconds: sermon.duration_seconds}
          )

        if is_nil(sermon) or sermon.duration_seconds <= 0 do
          Repo.rollback(:not_found)
        end

        if Enum.any?(intervals, fn [_start, finish] -> finish > sermon.duration_seconds end) do
          Repo.rollback(:invalid_playback_session)
        end

        # Serialize session lookup/creation for this listener and sermon, including
        # the case where no unfinished row exists yet.
        lock_key = "#{user_id}:#{sermon_id}"
        Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [lock_key])

        session =
          case Repo.one(
                 from session in PlaybackSession,
                   where:
                     session.user_id == ^user_id and session.sermon_id == ^sermon_id and
                       is_nil(session.completed_at),
                   order_by: [desc: session.updated_at, desc: session.inserted_at],
                   limit: 1,
                   lock: "FOR UPDATE"
               ) do
            nil ->
              %PlaybackSession{}
              |> PlaybackSession.changeset(%{
                session_id: Ecto.UUID.generate(),
                user_id: user_id,
                sermon_id: sermon_id,
                listened_seconds: 0,
                listened_segments: %{"intervals" => []}
              })
              |> Repo.insert!()

            existing ->
              existing
          end

        merged_intervals = merge_intervals(existing_intervals(session) ++ intervals)
        listened_seconds = coverage_seconds(merged_intervals)

        completed_at =
          if listened_seconds >= ceil(sermon.duration_seconds * @completion_threshold) do
            session.completed_at ||
              DateTime.utc_now() |> DateTime.truncate(:microsecond)
          else
            session.completed_at
          end

        session
        |> PlaybackSession.changeset(%{
          listened_seconds: listened_seconds,
          listened_segments: %{"intervals" => merged_intervals},
          completed_at: completed_at
        })
        |> Repo.update!()
      end)
      |> case do
        {:ok, session} -> {:ok, session}
        {:error, reason} -> {:error, reason}
      end
    else
      _ -> {:error, :invalid_playback_session}
    end
  end

  defp existing_intervals(%PlaybackSession{listened_segments: %{"intervals" => intervals}})
       when is_list(intervals),
       do: intervals

  defp existing_intervals(_session), do: []

  defp validate_intervals(intervals) when is_list(intervals) do
    parsed =
      Enum.reduce_while(intervals, {:ok, []}, fn
        [start_seconds, end_seconds], {:ok, acc}
        when is_integer(start_seconds) and is_integer(end_seconds) and
               start_seconds >= 0 and end_seconds > start_seconds ->
          {:cont, {:ok, [[start_seconds, end_seconds] | acc]}}

        _, _ ->
          {:halt, {:error, :invalid_playback_session}}
      end)

    case parsed do
      {:ok, values} -> {:ok, Enum.reverse(values)}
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

  defp coverage_seconds(intervals) do
    Enum.reduce(intervals, 0, fn [start_seconds, end_seconds], total ->
      total + end_seconds - start_seconds
    end)
  end

  defp qualifying_plays_query(start_at, end_at) do
    from session in PlaybackSession,
      where:
        session.inserted_at >= ^start_at and session.inserted_at < ^end_at and
          session.listened_seconds >= @minimum_play_seconds
  end

  defp current_week_bounds do
    now = DateTime.utc_now()
    date = DateTime.to_date(now)
    days_since_monday = rem(Date.day_of_week(date) + 6, 7)
    monday = Date.add(date, -days_since_monday)
    start_at = DateTime.new!(monday, ~T[00:00:00], "Etc/UTC")
    {start_at, DateTime.add(start_at, 7, :day)}
  end

  defp period_bounds(nil), do: {:ok, current_week_bounds()}
  defp period_bounds("this_week"), do: {:ok, current_week_bounds()}

  defp period_bounds("last_30_days"),
    do: {:ok, {DateTime.add(DateTime.utc_now(), -30, :day), DateTime.utc_now()}}

  defp period_bounds(_), do: {:error, :invalid_period}

  defp positive_integer(nil, default, _max), do: {:ok, default}

  defp positive_integer(value, _default, max)
       when is_integer(value) and value > 0 and value <= max, do: {:ok, value}

  defp positive_integer(value, _default, max) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number > 0 and number <= max -> {:ok, number}
      _ -> {:error, :invalid_limit}
    end
  end

  defp positive_integer(_, _, _), do: {:error, :invalid_limit}

  defp cast_uuid(value) when is_binary(value), do: Ecto.UUID.cast(value)
  defp cast_uuid(_), do: :error

  defp percentage(_numerator, 0), do: 0.0
  defp percentage(numerator, denominator), do: Float.round(numerator * 100 / denominator, 1)
end
