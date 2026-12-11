defmodule GodsWheelWeb.Admin.HomeCurationController do
  use GodsWheelWeb, :controller

  alias GodsWheel.HomeCuration
  alias GodsWheelWeb.Response

  def show(conn, _params) do
    case HomeCuration.get_admin_configuration() do
      {:ok, configuration} -> Response.send_success(conn, :ok, configuration)
    end
  end

  def save_draft(conn, %{"config" => config, "lock_version" => lock_version}) do
    case HomeCuration.save_draft(config, lock_version) do
      {:ok, configuration} ->
        Response.send_success(conn, :ok, %{
          has_unpublished_changes: configuration.draft_config != configuration.published_config,
          lock_version: configuration.lock_version
        })

      {:error, {:validation_errors, fields}} ->
        Response.send_validation_errors(conn, fields)

      {:error, :stale} ->
        stale_response(conn)

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(conn, :unprocessable_entity, changeset)
    end
  end

  def save_draft(conn, _params) do
    Response.send_validation_errors(conn, %{
      "config" => ["is required and must be an object"],
      "lock_version" => ["is required and must be an integer"]
    })
  end

  def publish(conn, %{"lock_version" => lock_version}) do
    case HomeCuration.publish(conn.assigns.current_user.id, lock_version) do
      {:ok, configuration} ->
        Response.send_success(conn, :ok, %{
          published_at: configuration.published_at,
          published_by_id: configuration.published_by_id,
          lock_version: configuration.lock_version,
          has_unpublished_changes: false
        })

      {:error, {:validation_errors, fields}} ->
        Response.send_validation_errors(conn, fields)

      {:error, :stale} ->
        stale_response(conn)

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(conn, :unprocessable_entity, changeset)
    end
  end

  def publish(conn, _params) do
    Response.send_validation_errors(conn, %{
      "lock_version" => ["is required and must be an integer"]
    })
  end

  def discard(conn, %{"lock_version" => lock_version}) do
    case HomeCuration.discard(lock_version) do
      {:ok, configuration} ->
        Response.send_success(conn, :ok, %{
          has_unpublished_changes: false,
          lock_version: configuration.lock_version
        })

      {:error, :stale} ->
        stale_response(conn)

      {:error, {:validation_errors, fields}} ->
        Response.send_validation_errors(conn, fields)

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(conn, :unprocessable_entity, changeset)
    end
  end

  def discard(conn, _params) do
    Response.send_validation_errors(conn, %{
      "lock_version" => ["is required and must be an integer"]
    })
  end

  defp stale_response(conn) do
    Response.send_error(
      conn,
      :conflict,
      "home_curation_conflict",
      "The configuration changed since it was loaded. Fetch the latest version before saving.",
      %{fields: %{lock_version: ["is stale"]}}
    )
  end
end
