defmodule GodsWheelWeb.Admin.SpeakerController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Sermons
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonJSON

  def index(conn, params), do: list_response(conn, Sermons.list_speakers(params))

  def show(conn, %{"id" => id}) do
    case Sermons.get_speaker(id) do
      {:ok, speaker} -> json(conn, SermonJSON.speaker_resource(speaker))
      {:error, :not_found} -> not_found(conn)
    end
  end

  def create(conn, params) do
    case Sermons.create_speaker(params) do
      {:ok, speaker} ->
        conn |> put_status(:created) |> json(SermonJSON.speaker_resource(speaker))

      {:error, changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_speaker",
          "The speaker details are invalid."
        )
    end
  end

  def update(conn, %{"id" => id} = params) do
    case Sermons.update_speaker(id, Map.drop(params, ["id"])) do
      {:ok, speaker} ->
        json(conn, SermonJSON.speaker_resource(speaker))

      {:error, :not_found} ->
        not_found(conn)

      {:error, changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_speaker",
          "The speaker could not be updated."
        )
    end
  end

  def delete(conn, %{"id" => id}) do
    case Sermons.delete_speaker(id) do
      {:ok, _speaker} ->
        Response.send_success(conn, :ok, %{message: "Speaker deleted successfully."})

      {:error, :not_found} ->
        not_found(conn)

      {:error, :in_use} ->
        Response.send_error(
          conn,
          :conflict,
          "speaker_in_use",
          "The speaker is assigned to one or more sermons."
        )

      {:error, _} ->
        Response.send_error(
          conn,
          :internal_server_error,
          "speaker_delete_failed",
          "The speaker could not be deleted."
        )
    end
  end

  defp list_response(conn, {:ok, result}), do: json(conn, SermonJSON.speakers(result))

  defp list_response(conn, {:error, {:invalid_pagination, field, message}}),
    do: invalid_query(conn, "invalid_pagination", field, message)

  defp list_response(conn, {:error, {:invalid_filter, field, message}}),
    do: invalid_query(conn, "invalid_filter", field, message)

  defp invalid_query(conn, code, field, message),
    do:
      Response.send_error(
        conn,
        :unprocessable_entity,
        code,
        "The #{field} query parameter is invalid.",
        %{fields: %{field => [message]}}
      )

  defp not_found(conn),
    do:
      Response.send_error(
        conn,
        :not_found,
        "speaker_not_found",
        "The requested speaker does not exist."
      )
end
