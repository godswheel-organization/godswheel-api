defmodule GodsWheelWeb.Admin.SermonUploadController do
  use GodsWheelWeb, :controller
  alias GodsWheel.Sermons.UploadBatches
  alias GodsWheelWeb.Response

  def create_single(conn, params) do
    case UploadBatches.create_single(params) do
      {:ok, result} ->
        Response.send_success(conn, :created, result)

      {:error, {:invalid_sermon_upload, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_sermon_upload", message)

      {:error, {:invalid_scripture, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_scripture", message)

      {:error, :bible_api_unavailable} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "bible_api_unavailable",
          "Scripture validation is temporarily unavailable."
        )

      {:error, :invalid_speaker} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_speaker",
          "The selected speaker does not exist."
        )

      {:error, :invalid_categories} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_categories",
          "One or more selected categories do not exist."
        )

      {:error, reason} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "sermon_upload_invalid",
          "The sermon upload could not be initialized.",
          %{reason: inspect(reason)}
        )
    end
  end

  def upload_single_audio(conn, %{"upload_id" => upload_id, "file" => file}),
    do: upload_single(conn, upload_id, :audio, file)

  def upload_single_thumbnail(conn, %{"upload_id" => upload_id, "file" => file}),
    do: upload_single(conn, upload_id, :thumbnail, file)

  defp upload_single(conn, upload_id, kind, file) do
    case UploadBatches.upload_single_file(upload_id, kind, file) do
      {:ok, result} ->
        Response.send_success(conn, :ok, result)

      {:error, :not_found} ->
        Response.send_error(
          conn,
          :not_found,
          "upload_not_found",
          "The standalone upload was not found."
        )

      {:error, :storage_not_configured} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "storage_not_configured",
          "Object storage is not configured."
        )

      {:error, {:storage_request_failed, reason}} ->
        Response.send_error(
          conn,
          :bad_gateway,
          "storage_request_failed",
          "Tigris could not complete the storage request.",
          %{reason: inspect(reason)}
        )

      {:error, reason} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_file_upload",
          "The uploaded file does not match its declaration.",
          %{reason: inspect(reason)}
        )
    end
  end

  def finalize_single(conn, %{"upload_id" => upload_id}) do
    case UploadBatches.finalize_single(upload_id) do
      {:ok, upload} ->
        Response.send_success(conn, :accepted, %{upload_id: upload.id, status: upload.status})

      {:error, :not_found} ->
        Response.send_error(
          conn,
          :not_found,
          "upload_not_found",
          "The standalone upload was not found."
        )

      {:error, :object_not_found} ->
        Response.send_error(
          conn,
          :conflict,
          "uploads_incomplete",
          "The declared audio or thumbnail has not been uploaded."
        )

      {:error, reason} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "upload_processing_unavailable",
          "The sermon upload could not be queued.",
          %{reason: inspect(reason)}
        )
    end
  end

  def create(conn, params) do
    case UploadBatches.create(params) do
      {:ok, result} ->
        Response.send_success(conn, :created, serialize_batch_result(result))

      {:error, {:invalid_batch, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_batch", message)

      {:error, {:invalid_sermon_upload, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_sermon_upload", message)

      {:error, {:invalid_scripture, message}} ->
        Response.send_error(conn, :unprocessable_entity, "invalid_scripture", message)

      {:error, :bible_api_unavailable} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "bible_api_unavailable",
          "Scripture validation is temporarily unavailable."
        )

      {:error, :invalid_speaker} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_speaker",
          "The selected speaker does not exist."
        )

      {:error, :invalid_categories} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_categories",
          "One or more selected categories do not exist."
        )

      {:error, reason} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "sermon_upload_invalid",
          "The sermon upload could not be initialized.",
          %{reason: inspect(reason)}
        )
    end
  end

  # Keep Ecto structs inside the domain layer. Only expose an explicit,
  # JSON-safe representation of the batch initialization result.
  defp serialize_batch_result(%{batch: batch, uploads: uploads}) do
    %{
      batch: %{
        id: batch.id,
        status: batch.status,
        total_count: batch.total_count,
        completed_count: batch.completed_count,
        failed_count: batch.failed_count,
        inserted_at: batch.inserted_at,
        updated_at: batch.updated_at
      },
      uploads:
        Enum.map(uploads, fn %{upload_id: upload_id, files: files} ->
          %{upload_id: upload_id, files: files}
        end)
    }
  end

  def upload_audio(conn, %{"batch_id" => batch_id, "upload_id" => upload_id, "file" => file}) do
    upload(conn, batch_id, upload_id, :audio, file)
  end

  def upload_thumbnail(conn, %{"batch_id" => batch_id, "upload_id" => upload_id, "file" => file}) do
    upload(conn, batch_id, upload_id, :thumbnail, file)
  end

  defp upload(conn, batch_id, upload_id, kind, file) do
    case UploadBatches.upload_file(batch_id, upload_id, kind, file) do
      {:ok, result} ->
        Response.send_success(conn, :ok, result)

      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "upload_not_found", "The upload was not found.")

      {:error, :storage_not_configured} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "storage_not_configured",
          "Object storage is not configured. Check the Tigris bucket and credentials."
        )

      {:error, {:storage_request_failed, reason}} ->
        Response.send_error(
          conn,
          :bad_gateway,
          "storage_request_failed",
          "The file was validated, but Tigris could not complete the storage request.",
          %{reason: inspect(reason)}
        )

      {:error, reason} ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_file_upload",
          "The uploaded file does not match its declaration.",
          %{reason: inspect(reason)}
        )
    end
  end

  def finalize(conn, %{"id" => id}) do
    case UploadBatches.finalize(id) do
      {:ok, batch} ->
        Response.send_success(conn, :accepted, %{batch_id: batch.id, status: batch.status})

      {:error, :not_found} ->
        Response.send_error(conn, :not_found, "batch_not_found", "Upload batch not found.")

      {:error, :uploads_incomplete} ->
        Response.send_error(
          conn,
          :conflict,
          "uploads_incomplete",
          "All declared files must be uploaded before finalizing the batch."
        )

      {:error, reason} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "upload_processing_unavailable",
          "The batch could not be queued for processing.",
          %{reason: inspect(reason)}
        )
    end
  end
end
