defmodule GodsWheelWeb.Admin.SermonReportController do
  use GodsWheelWeb, :controller

  alias GodsWheel.SermonReports
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonReportJSON

  def index(conn, params) do
    case SermonReports.list_reports(params) do
      {:ok, result} ->
        json(conn, SermonReportJSON.index(result))

      {:error, :invalid_pagination} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_pagination",
          "page and page_size must be positive integers; page_size cannot exceed 100."
        )

      {:error, :invalid_filter} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_report_filter",
          "The status, sermon_id, or user_id filter is invalid."
        )
    end
  end

  def show(conn, %{"id" => id}) do
    case SermonReports.get_report(id) do
      {:ok, report} ->
        json(conn, SermonReportJSON.show(report))

      {:error, :not_found} ->
        not_found(conn)

      {:error, :invalid_id} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_report_id",
          "The report ID must be a valid UUID."
        )
    end
  end

  def update(conn, %{"id" => id, "status" => status}) do
    case SermonReports.update_report_status(id, status) do
      {:ok, report} ->
        json(conn, SermonReportJSON.show(report))

      {:error, :not_found} ->
        not_found(conn)

      {:error, :invalid_id} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_report_id",
          "The report ID must be a valid UUID."
        )

      {:error, :invalid_status} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_report_status",
          "Status must be pending, under_review, resolved, or dismissed."
        )

      {:error, changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_report_status",
          "The report status is invalid."
        )
    end
  end

  def update(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "missing_report_status",
      "Provide a report status."
    )
  end

  def delete(conn, %{"id" => id}) do
    case SermonReports.soft_delete_report(id) do
      {:ok, _report} ->
        Response.send_success(conn, :ok, %{message: "Report deleted successfully."})

      {:error, :not_found} ->
        not_found(conn)

      {:error, :invalid_id} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_report_id",
          "The report ID must be a valid UUID."
        )
    end
  end

  defp not_found(conn) do
    Response.send_error(
      conn,
      :not_found,
      "sermon_report_not_found",
      "The requested report does not exist."
    )
  end
end
