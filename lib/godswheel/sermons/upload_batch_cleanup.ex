defmodule GodsWheel.Sermons.UploadBatchCleanup do
  use GenServer
  import Ecto.Query

  alias GodsWheel.Repo
  alias GodsWheel.Storage
  alias GodsWheel.Sermons.{SermonUpload, SermonUploadBatch}

  @default_interval_ms 60 * 60 * 1_000
  @default_retention_days 7

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    schedule_cleanup()

    {:ok,
     %{
       interval_ms:
         Application.get_env(:godswheel, :sermon_upload_cleanup_interval_ms, @default_interval_ms)
     }}
  end

  @impl true
  def handle_info(:cleanup, state) do
    cleanup_abandoned_batches()
    schedule_cleanup(state.interval_ms)
    {:noreply, state}
  end

  defp cleanup_abandoned_batches do
    retention_days =
      Application.get_env(
        :godswheel,
        :sermon_upload_batch_retention_days,
        @default_retention_days
      )

    cutoff = DateTime.add(DateTime.utc_now(), -retention_days * 86_400, :second)

    from(batch in SermonUploadBatch,
      where: batch.status == "pending" and batch.updated_at < ^cutoff,
      select: batch.id
    )
    |> Repo.all()
    |> Enum.each(&claim_and_cleanup/1)

    from(batch in SermonUploadBatch, where: batch.status == "deleting", select: batch.id)
    |> Repo.all()
    |> Enum.each(&cleanup_claimed_batch/1)
  end

  defp claim_and_cleanup(batch_id) do
    claimed =
      Repo.update_all(
        from(batch in SermonUploadBatch,
          where: batch.id == ^batch_id and batch.status == "pending"
        ),
        set: [status: "deleting", updated_at: DateTime.utc_now()]
      )

    if claimed == {1, nil}, do: cleanup_claimed_batch(batch_id)
  end

  defp cleanup_claimed_batch(batch_id) do
    uploads = Repo.all(from(upload in SermonUpload, where: upload.batch_id == ^batch_id))

    results =
      Enum.flat_map(uploads, fn upload ->
        [upload.audio_key, upload.thumbnail_key]
        |> Enum.reject(&is_nil/1)
        |> Enum.map(&Storage.delete_object/1)
      end)

    if Enum.all?(results, &(&1 == :ok)) do
      Repo.delete_all(
        from(batch in SermonUploadBatch,
          where: batch.id == ^batch_id and batch.status == "deleting"
        )
      )
    end
  end

  defp schedule_cleanup(interval \\ @default_interval_ms) do
    Process.send_after(self(), :cleanup, interval)
  end
end
