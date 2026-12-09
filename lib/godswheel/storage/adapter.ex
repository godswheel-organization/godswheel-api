defmodule GodsWheel.Storage.Adapter do
  @callback retrieval_url(object_key :: String.t()) ::
              {:ok, %{url: String.t(), expires_at: String.t() | nil}}
              | {:error, :invalid_object_key | :storage_not_configured}
  @callback upload_file(
              local_path :: String.t(),
              object_key :: String.t(),
              content_type :: String.t()
            ) ::
              :ok | {:error, :invalid_object_key | :storage_not_configured | term()}
  @callback object_exists?(object_key :: String.t(), expected_size :: non_neg_integer()) ::
              :ok | {:error, :object_not_found | :object_size_mismatch | :storage_not_configured}
  @callback delete_object(object_key :: String.t()) :: :ok | {:error, term()}
end
