defmodule GodsWheel.Sermons.SermonStorageCleanupWorker do
  use Oban.Worker, queue: :sermon_uploads, max_attempts: 10

  alias GodsWheel.Storage

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"object_keys" => object_keys}}) when is_list(object_keys) do
    Enum.reduce_while(object_keys, :ok, fn object_key, :ok ->
      case Storage.delete_object(object_key) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:storage_delete_failed, object_key, reason}}}
      end
    end)
  end

  def perform(_job), do: {:error, :invalid_cleanup_job}
end
