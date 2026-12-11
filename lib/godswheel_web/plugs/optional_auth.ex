defmodule GodsWheelWeb.Plugs.OptionalAuth do
  @moduledoc """
  Optionally authenticates a bearer token.

  Missing, invalid, expired, or revoked tokens are treated as anonymous requests.
  """

  import Plug.Conn

  alias GodsWheel.Accounts
  alias GodsWheelWeb.JWT

  def init(opts), do: opts

  def call(conn, _opts) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] when token != "" ->
        authenticate_if_valid(conn, token)

      _ ->
        conn
    end
  end

  defp authenticate_if_valid(conn, token) do
    with {:ok, claims} <- JWT.verify(token),
         true <- Accounts.active_session?(claims["sid"], token),
         %{deactivated_at: nil} = user <- Accounts.get_user(claims["sub"]) do
      :ok = Accounts.touch_last_active(user.id)

      conn
      |> assign(:current_user, user)
      |> assign(:current_session_id, claims["sid"])
    else
      _ -> conn
    end
  end
end
