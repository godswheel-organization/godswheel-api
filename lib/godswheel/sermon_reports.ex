defmodule GodsWheel.SermonReports do
  import Ecto.Query, warn: false

  alias GodsWheel.Repo
  alias GodsWheel.Sermons.{Sermon, SermonReport}

  @default_page_size 20
  @max_page_size 100
  @statuses [:pending, :under_review, :resolved, :dismissed]

  def create_report(user_id, sermon_id, attrs) when is_map(attrs) do
    with {:ok, user_id} <- cast_uuid(user_id),
         {:ok, sermon_id} <- cast_uuid(sermon_id),
         true <- Repo.exists?(from sermon in Sermon.published(), where: sermon.id == ^sermon_id) do
      %SermonReport{}
      |> SermonReport.create_changeset(%{
        user_id: user_id,
        sermon_id: sermon_id,
        description: Map.get(attrs, "description", Map.get(attrs, :description))
      })
      |> Repo.insert()
    else
      false -> {:error, :sermon_not_found}
      :error -> {:error, :invalid_id}
    end
  end

  def create_report(_user_id, _sermon_id, _attrs), do: {:error, :invalid_attributes}

  def list_reports(params \\ %{}) do
    with {:ok, page, page_size} <- pagination(params),
         {:ok, filters} <- filters(params) do
      query =
        from report in SermonReport,
          where: is_nil(report.deleted_at),
          preload: [:sermon, :user]

      query = apply_filters(query, filters)
      total_entries = Repo.aggregate(query, :count, :id)

      entries =
        query
        |> order_by([report], desc: report.inserted_at, desc: report.id)
        |> limit(^page_size)
        |> offset(^((page - 1) * page_size))
        |> Repo.all()

      {:ok,
       %{
         entries: entries,
         meta: %{
           page: page,
           page_size: page_size,
           total_entries: total_entries,
           total_pages: ceil(total_entries / page_size)
         }
       }}
    end
  end

  def get_report(id) do
    with {:ok, id} <- cast_uuid(id) do
      case Repo.one(
             from report in SermonReport,
               where: report.id == ^id and is_nil(report.deleted_at),
               preload: [:sermon, :user]
           ) do
        nil -> {:error, :not_found}
        report -> {:ok, report}
      end
    else
      :error -> {:error, :invalid_id}
    end
  end

  def update_report_status(id, status) do
    with {:ok, id} <- cast_uuid(id) do
      case cast_status(status) do
        {:ok, status} ->
          case active_report(id) do
            %SermonReport{} = report ->
              report
              |> SermonReport.status_changeset(%{status: status})
              |> Repo.update()
              |> case do
                {:ok, updated} -> {:ok, Repo.preload(updated, [:sermon, :user])}
                error -> error
              end

            nil ->
              {:error, :not_found}
          end

        :error ->
          {:error, :invalid_status}
      end
    else
      :error -> {:error, :invalid_id}
    end
  end

  def soft_delete_report(id) do
    with {:ok, id} <- cast_uuid(id),
         %SermonReport{} = report <- active_report(id) do
      now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

      report
      |> Ecto.Changeset.change(deleted_at: now)
      |> Repo.update()
    else
      :error -> {:error, :invalid_id}
      nil -> {:error, :not_found}
    end
  end

  defp active_report(id) do
    Repo.one(from report in SermonReport, where: report.id == ^id and is_nil(report.deleted_at))
  end

  defp cast_uuid(value) when is_binary(value), do: Ecto.UUID.cast(value)
  defp cast_uuid(_), do: :error

  defp cast_status(status) when is_atom(status) and status in @statuses,
    do: {:ok, status}

  defp cast_status(status) when is_binary(status) do
    case Enum.find(@statuses, &(Atom.to_string(&1) == status)) do
      nil -> :error
      value -> {:ok, value}
    end
  end

  defp cast_status(_), do: :error

  defp pagination(params) do
    with {:ok, page} <- positive_integer(Map.get(params, "page", "1")),
         {:ok, page_size} <- positive_integer(Map.get(params, "page_size", @default_page_size)),
         true <- page_size <= @max_page_size do
      {:ok, page, page_size}
    else
      _ -> {:error, :invalid_pagination}
    end
  end

  defp positive_integer(value) when is_integer(value) and value > 0, do: {:ok, value}

  defp positive_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number > 0 -> {:ok, number}
      _ -> :error
    end
  end

  defp positive_integer(_), do: :error

  defp filters(params) do
    with {:ok, status} <- optional_status(Map.get(params, "status")),
         {:ok, sermon_id} <- optional_uuid(Map.get(params, "sermon_id")),
         {:ok, user_id} <- optional_uuid(Map.get(params, "user_id")) do
      {:ok, %{status: status, sermon_id: sermon_id, user_id: user_id}}
    else
      _ -> {:error, :invalid_filter}
    end
  end

  defp optional_status(nil), do: {:ok, nil}
  defp optional_status(value), do: cast_status(value)
  defp optional_uuid(nil), do: {:ok, nil}
  defp optional_uuid(value), do: cast_uuid(value)

  defp apply_filters(query, filters) do
    query
    |> maybe_filter(:status, filters.status)
    |> maybe_filter(:sermon_id, filters.sermon_id)
    |> maybe_filter(:user_id, filters.user_id)
  end

  defp maybe_filter(query, _field, nil), do: query

  defp maybe_filter(query, field, value) do
    where(query, [report], field(report, ^field) == ^value)
  end
end
