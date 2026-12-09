defmodule GodsWheelWeb.Sermon.CategoryController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Sermons
  alias GodsWheelWeb.Response
  alias GodsWheelWeb.Sermon.SermonJSON

  def sermon_count(conn, %{"category_id" => category_id}) do
    case Sermons.count_sermons_in_category(category_id, conn.assigns[:current_user]) do
      {:ok, count} ->
        json(conn, Response.success(%{category_id: category_id, sermon_count: count}))

      {:error, :invalid_category_id} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_category_id",
          "The category ID must be a valid UUID."
        )

      {:error, :category_not_found} ->
        Response.send_error(conn, :not_found, "category_not_found", "Category not found.")
    end
  end

  def index(conn, params) do
    case Sermons.list_categories(params) do
      {:ok, result} ->
        json(conn, SermonJSON.categories(result))

      {:error, {:invalid_pagination, field, message}} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_pagination",
          "The #{field} query parameter is invalid.",
          %{fields: %{field => [message]}}
        )

      {:error, {:invalid_filter, field, message}} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_filter",
          "The #{field} query parameter is invalid.",
          %{fields: %{field => [message]}}
        )
    end
  end
end
