defmodule GodsWheelWeb.Sermon.SermonController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Sermons
  alias GodsWheel.Storage
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonJSON

  def index(conn, params) do
    case Sermons.list_sermons(params, conn.assigns[:current_user]) do
      {:ok, result} ->
        json(conn, SermonJSON.index(result, conn.assigns[:current_user]))

      {:error, reason} ->
        render_error(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    case Sermons.get_sermon(id, conn.assigns[:current_user]) do
      {:ok, sermon} ->
        json(conn, SermonJSON.show(sermon, conn.assigns[:current_user]))

      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "sermon_not_found", "Sermon not found.")
    end
  end

  def update(conn, %{"id" => id} = params) do
    attrs = Map.drop(params, ["id"])

    case Sermons.update_sermon(id, attrs) do
      {:ok, sermon, scripture_validation} ->
        json(
          conn,
          SermonJSON.show(sermon, conn.assigns[:current_user], scripture_validation)
        )

      {:ok, sermon} ->
        json(conn, SermonJSON.show(sermon, conn.assigns[:current_user]))

      {:error, {:validation_errors, fields}} ->
        Response.send_validation_errors(conn, fields)

      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "sermon_not_found", "Sermon not found.")

      {:error, :empty_update} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "empty_update",
          "Provide at least one editable sermon field."
        )

      {:error, {:invalid_publication, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_publication", message)

      {:error, {:invalid_categories, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_categories", message)

      {:error, {:invalid_scriptures, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_scriptures", message)

      {:error, :invalid_ids} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_ids",
          "The sermon ID or an associated ID is invalid."
        )

      :error ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_sermon_id",
          "The sermon ID must be a valid UUID."
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "sermon_update_invalid",
          "The sermon could not be updated."
        )

      {:error, :invalid_attributes} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_sermon_attributes",
          "The supplied sermon attributes are invalid."
        )

      {:error, _reason} ->
        Response.send_error(
          conn,
          :internal_server_error,
          "sermon_update_failed",
          "The sermon update failed because of an unexpected server error."
        )
    end
  end

  def bulk_delete(conn, %{"sermon_ids" => sermon_ids}) do
    case Sermons.delete_sermons(sermon_ids) do
      {:ok, result} ->
        Response.send_success(conn, :ok, result)

      {:error, :not_found} ->
        Response.send_error(
          conn,
          :not_found,
          "sermon_not_found",
          "One or more sermons were not found. No sermons were deleted."
        )

      {:error, :empty_ids} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "empty_sermon_ids",
          "Provide at least one sermon ID."
        )

      {:error, :invalid_ids} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_sermon_ids",
          "Every sermon ID must be a valid UUID."
        )

      {:error, {:cleanup_enqueue_failed, reason}} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "cleanup_enqueue_failed",
          "The sermons could not be deleted because storage cleanup could not be scheduled.",
          %{reason: inspect(reason)}
        )

      {:error, reason} ->
        Response.send_error(
          conn,
          :internal_server_error,
          "sermon_delete_failed",
          "The sermons could not be deleted.",
          %{reason: inspect(reason)}
        )
    end
  end

  def bulk_delete(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_sermon_ids",
      "sermon_ids must be a non-empty list of UUIDs."
    )
  end

  def audio(conn, %{"id" => id}) do
    with {:ok, audio_key} <- Sermons.get_sermon_audio(id, conn.assigns[:current_user]),
         {:ok, retrieval} <- Storage.retrieval_url(audio_key) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> json(Response.success(retrieval))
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

      {:error, :invalid_object_key} ->
        Response.send_error(conn, :not_found, "audio_not_found", "Audio is not available.")
    end
  end

  def thumbnail(conn, %{"id" => id}) do
    with {:ok, thumbnail_key} <- Sermons.get_sermon_thumbnail(id, conn.assigns[:current_user]),
         {:ok, retrieval} <- Storage.retrieval_url(thumbnail_key) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> json(Response.success(retrieval))
    else
      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "sermon_not_found", "Sermon not found.")

      {:error, :thumbnail_not_found} ->
        Response.send_error(
          conn,
          :not_found,
          "thumbnail_not_found",
          "Thumbnail is not available."
        )

      {:error, :storage_not_configured} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "thumbnail_storage_unavailable",
          "Thumbnail retrieval is temporarily unavailable."
        )

      {:error, :invalid_object_key} ->
        Response.send_error(
          conn,
          :not_found,
          "thumbnail_not_found",
          "Thumbnail is not available."
        )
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
