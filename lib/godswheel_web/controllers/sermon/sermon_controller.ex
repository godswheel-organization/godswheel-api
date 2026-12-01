defmodule GodsWheelWeb.Sermon.SermonController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Sermons
  alias GodsWheel.Storage
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonJSON

  def index(conn, params) do
    case Sermons.list_sermons(params, conn.assigns[:current_user]) do
      {:ok, result} ->
        json(conn, SermonJSON.index(result))

      {:error, reason} ->
        render_error(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    case Sermons.get_sermon(id, conn.assigns[:current_user]) do
      {:ok, sermon} ->
        json(conn, SermonJSON.show(sermon))

      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "sermon_not_found", "Sermon not found.")
    end
  end

  def audio(conn, %{"id" => id}) do
    with {:ok, audio_key} <- Sermons.get_sermon_audio(id, conn.assigns[:current_user]),
         {:ok, playback} <- Storage.playback_url(audio_key) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> json(Response.success(playback))
    else
      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "sermon_not_found", "Sermon not found.")

      {:error, :audio_not_found} ->
        Response.send_error(conn, :not_found, "audio_not_found", "Audio is not available.")

      {:error, :storage_not_configured} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "audio_storage_unavailable",
          "Audio playback is temporarily unavailable."
        )

      {:error, :invalid_audio_key} ->
        Response.send_error(conn, :not_found, "audio_not_found", "Audio is not available.")
    end
  end

  defp render_error(conn, {:invalid_pagination, field, message}) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_pagination",
      "The #{field} query parameter is invalid.",
      %{fields: %{field => [message]}}
    )
  end

  defp render_error(conn, {:invalid_filter, field, message}) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_filter",
      "The #{field} query parameter is invalid.",
      %{fields: %{field => [message]}}
    )
  end
end
