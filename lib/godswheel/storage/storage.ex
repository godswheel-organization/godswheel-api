defmodule GodsWheel.Storage do
  @moduledoc """
  Provider-independent interface for object storage operations.
  """

  @spec retrieval_url(String.t()) ::
          {:ok, %{url: String.t(), expires_at: String.t() | nil}}
          | {:error, :invalid_object_key | :storage_not_configured}
  def retrieval_url(object_url) do
    case URI.parse(object_url) do
      %URI{scheme: scheme} when scheme in ["http", "https"] ->
        {:ok, %{url: object_url, expires_at: nil}}

      _ ->
        adapter().retrieval_url(object_url)
    end
  end

  def upload_file(local_path, key, content_type),
    do: adapter().upload_file(local_path, key, content_type)

  def object_exists?(key, expected_size), do: adapter().object_exists?(key, expected_size)
  def delete_object(key), do: adapter().delete_object(key)

  defp adapter do
    Application.get_env(:godswheel, :storage_adapter, GodsWheel.Storage.Tigris)
  end
end
