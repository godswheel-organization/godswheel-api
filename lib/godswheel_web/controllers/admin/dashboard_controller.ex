defmodule GodsWheelWeb.Admin.DashboardController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Admin.Dashboard
  alias GodsWheelWeb.{Response}

  def overview(conn, _params) do
    json(conn, Response.success(Dashboard.overview()))
  end

  def listening_activity(conn, params) do
    case Dashboard.listening_activity(params) do
      {:ok, data} ->
        json(conn, Response.success(data))

      {:error, :invalid_period} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_period",
          "period must be this_week or last_30_days."
        )
    end
  end
end
