defmodule GodsWheelWeb.Admin.CategoryController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Sermons
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonJSON

  def create(conn, params) do
    case Sermons.create_category(params) do
      {:ok, category} ->
        conn |> put_status(:created) |> json(SermonJSON.category_resource(category))

      {:error, changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_category",
          "The category details are invalid."
        )
    end
  end

  def update(conn, %{"id" => id} = params) do
    case Sermons.update_category(id, Map.drop(params, ["id"])) do
      {:ok, category} ->
        json(conn, SermonJSON.category_resource(category))

      {:error, :not_found} ->
        not_found(conn, "category_not_found", "The requested category does not exist.")

      {:error, changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_category",
          "The category could not be updated."
        )
    end
  end

  def delete(conn, %{"id" => id}) do
    case Sermons.delete_category(id) do
      {:ok, _category} ->
        Response.send_success(conn, :ok, %{message: "Category deleted successfully."})

      {:error, :not_found} ->
        not_found(conn, "category_not_found", "The requested category does not exist.")

      {:error, :in_use} ->
        Response.send_error(
          conn,
          :conflict,
          "category_in_use",
          "The category is assigned to one or more sermons."
        )

      {:error, _} ->
        Response.send_error(
          conn,
          :internal_server_error,
          "category_delete_failed",
          "The category could not be deleted."
        )
    end
  end

  defp not_found(conn, code, message), do: Response.send_error(conn, :not_found, code, message)
end
