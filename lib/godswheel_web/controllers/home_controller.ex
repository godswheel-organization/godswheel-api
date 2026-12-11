defmodule GodsWheelWeb.HomeController do
  use GodsWheelWeb, :controller

  alias GodsWheel.HomeCuration
  alias GodsWheelWeb.Response

  def show(conn, _params) do
    case HomeCuration.get_published_home() do
      {:ok, home} -> Response.send_success(conn, :ok, home)
    end
  end
end
