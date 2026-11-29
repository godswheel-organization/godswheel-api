defmodule GodsWheelWeb.Plugs.RequireAdmin do
  import Plug.Conn

  alias GodsWheelWeb.Response

  def init(opts), do: opts

  def call(%Plug.Conn{assigns: %{current_user: %{is_admin: true}}} = conn, _opts),
    do: conn

  def call(conn, _opts) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(
      :forbidden,
      Jason.encode!(Response.error("admin_access_required", "Administrator access required."))
    )
    |> halt()
  end
end
