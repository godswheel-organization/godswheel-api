defmodule GodsWheelWeb.Sermon.SermonUserController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Sermons
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonJSON

  def progress(conn, %{"id" => sermon_id}) do
    case Sermons.get_sermon_progress(conn.assigns.current_user.id, sermon_id) do
      {:ok, progress} ->
        json(conn, Response.success(progress_data(progress)))

      {:error, :not_found} ->
        sermon_not_found(conn)
    end
  end

  def save_progress(conn, %{"id" => sermon_id} = params) do
    case Sermons.save_sermon_progress(
           conn.assigns.current_user.id,
           sermon_id,
           params["position_seconds"]
         ) do
      {:ok, progress} ->
        json(conn, Response.success(progress_data(progress)))

      {:error, :invalid_position} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_position",
          "position_seconds must be a non-negative integer.",
          %{fields: %{position_seconds: ["must be a non-negative integer"]}}
        )

      {:error, :not_found} ->
        sermon_not_found(conn)

      {:error, {:persistence_unavailable, _reason}} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "playback_progress_unavailable",
          "Playback progress could not be saved right now. Please retry shortly."
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_playback_position",
          "position_seconds must be a non-negative integer."
        )
    end
  end

  def record_playback_session(conn, %{"id" => sermon_id} = params) do
    user_id = conn.assigns.current_user.id
    intervals = params["listened_segments"]

    case Sermons.PlaybackAnalyticsBuffer.put(user_id, sermon_id, intervals) do
      {:ok, :buffered} ->
        if params["flush"] == true do
          case Sermons.PlaybackAnalyticsBuffer.flush_session(user_id, sermon_id) do
            {:ok, session} ->
              Response.send_success(conn, :accepted, %{
                session_id: session.session_id,
                status: "flushed",
                listened_seconds: session.listened_seconds,
                completed: not is_nil(session.completed_at)
              })

            {:error, :not_found} ->
              sermon_not_found(conn)

            {:error, _reason} ->
              invalid_playback_session(conn)
          end
        else
          Response.send_success(conn, :accepted, %{status: "buffered"})
        end

      {:error, _reason} ->
        invalid_playback_session(conn)
    end
  end

  def record_playback_session(conn, _params), do: invalid_playback_session(conn)

  defp invalid_playback_session(conn) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_playback_session",
      "Provide listened_segments as an array of [start_seconds, end_seconds] intervals."
    )
  end

  def note(conn, %{"id" => sermon_id}) do
    case Sermons.get_sermon_note(conn.assigns.current_user.id, sermon_id) do
      {:ok, note} ->
        json(conn, Response.success(note_data(note)))

      {:error, :not_found} ->
        sermon_not_found(conn)
    end
  end

  def save_note(conn, %{"id" => sermon_id, "content" => content}) when is_binary(content) do
    case Sermons.save_sermon_note(conn.assigns.current_user.id, sermon_id, content) do
      {:ok, note} ->
        json(conn, Response.success(note_data(note)))

      {:error, :not_found} ->
        sermon_not_found(conn)

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_sermon_note",
          "The supplied sermon note is invalid."
        )
    end
  end

  def save_note(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_note",
      "content must be a string.",
      %{fields: %{content: ["must be a string"]}}
    )
  end

  def bookmarks(conn, params) do
    case Sermons.list_bookmarked_sermons(conn.assigns.current_user.id, params) do
      {:ok, result} ->
        json(conn, SermonJSON.index(result))

      {:error, reason} ->
        render_error(conn, reason)
    end
  end

  def create_bookmark(conn, %{"id" => sermon_id}) do
    case Sermons.create_sermon_bookmark(conn.assigns.current_user.id, sermon_id) do
      :ok ->
        Response.send_success(conn, :created, %{message: "Sermon bookmarked."})

      {:error, :not_found} ->
        sermon_not_found(conn)

      {:error, _reason} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "bookmark_failed",
          "Could not bookmark sermon."
        )
    end
  end

  def delete_bookmark(conn, %{"id" => sermon_id}) do
    case Sermons.delete_sermon_bookmark(conn.assigns.current_user.id, sermon_id) do
      :ok ->
        Response.send_success(conn, :ok, %{message: "Bookmark removed."})

      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "bookmark_not_found", "Bookmark not found.")
    end
  end

  defp progress_data(nil), do: nil

  defp progress_data(progress) do
    %{
      sermon_id: progress.sermon_id,
      position_seconds: progress.position_seconds,
      position_updated_at: progress.position_updated_at,
      updated_at: progress.updated_at
    }
  end

  defp note_data(nil), do: nil

  defp note_data(note) do
    %{
      sermon_id: note.sermon_id,
      content: note.content,
      inserted_at: note.inserted_at,
      updated_at: note.updated_at
    }
  end

  defp sermon_not_found(conn) do
    Response.send_error(conn, :not_found, "sermon_not_found", "Sermon not found.")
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
