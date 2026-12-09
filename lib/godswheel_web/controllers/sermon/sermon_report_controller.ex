defmodule GodsWheelWeb.Sermon.SermonReportController do
  use GodsWheelWeb, :controller

  alias GodsWheel.SermonReports
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonReportJSON

  def create(conn, %{"sermon_id" => sermon_id} = params) do
    user = conn.assigns.current_user

    case SermonReports.create_report(user.id, sermon_id, params) do
      {:ok, report} ->
        report = GodsWheel.Repo.preload(report, [:sermon, :user])
        conn |> put_status(:created) |> json(SermonReportJSON.show(report))

      {:error, :sermon_not_found} ->
        Response.send_error(
          conn,
          :not_found,
          "sermon_not_found",
          "The requested published sermon does not exist."
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        if unique_violation?(changeset) do
          Response.send_error(
            conn,
            :conflict,
            "sermon_already_reported",
            "You have already submitted a report for this sermon."
          )
        else
          Response.send_changeset_error(
            conn,
            :unprocessable_entity,
            changeset,
            "invalid_sermon_report",
            "The report description is invalid."
          )
        end

      {:error, :invalid_id} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_sermon_id",
          "The sermon ID must be a valid UUID."
        )

      _ ->
        Response.send_error(
          conn,
          :internal_server_error,
          "sermon_report_create_failed",
          "The report could not be submitted."
        )
    end
  end

  def create(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_sermon_report",
      "A sermon ID and report description are required."
    )
  end

  defp unique_violation?(changeset) do
    Enum.any?(changeset.errors, fn
      {:sermon_id, {_, opts}} -> opts[:constraint] == :unique
      {:user_id, {_, opts}} -> opts[:constraint] == :unique
      _ -> false
    end)
  end
end
