defmodule GodsWheel.Storage.Tigris do
  @behaviour GodsWheel.Storage.Adapter

  @default_endpoint "https://t3.storage.dev"
  @default_region "auto"
  @default_url_ttl_seconds 14_400
  @max_url_ttl_seconds 604_800

  @impl true
  def retrieval_url(object_key) when is_binary(object_key) do
    with {:ok, config} <- storage_config(),
         {:ok, object_key} <- normalize_object_key(object_key),
         {:ok, url} <- presigned_url(config, object_key) do
      expires_at =
        DateTime.utc_now()
        |> DateTime.add(config.url_ttl_seconds, :second)
        |> DateTime.to_iso8601()

      {:ok, %{url: url, expires_at: expires_at}}
    end
  end

  def retrieval_url(_object_key), do: {:error, :invalid_object_key}

  @impl true
  def upload_file(local_path, object_key, content_type)
      when is_binary(local_path) and is_binary(content_type) do
    with {:ok, config} <- storage_config(),
         {:ok, object_key} <- normalize_object_key(object_key),
         {:ok, _result} <-
           ExAws.S3.Upload.stream_file(local_path)
           |> ExAws.S3.upload(config.bucket, object_key, content_type: content_type)
           |> ExAws.request(ex_aws_config(config)) do
      :ok
    else
      {:error, :storage_not_configured} = error -> error
      {:error, reason} -> {:error, {:storage_request_failed, reason}}
    end
  rescue
    error -> {:error, {:storage_request_failed, error}}
  end

  def upload_file(_, _, _), do: {:error, :invalid_object_key}

  @impl true
  def object_exists?(object_key, expected_size)
      when is_integer(expected_size) and expected_size > 0 do
    with {:ok, config} <- storage_config(),
         {:ok, object_key} <- normalize_object_key(object_key) do
      s3_config = ex_aws_config(config)

      case ExAws.S3.head_object(config.bucket, object_key) |> ExAws.request(s3_config) do
        {:ok, %{headers: headers}} ->
          case Enum.find(headers, fn {key, _} -> String.downcase(key) == "content-length" end) do
            {_, value} ->
              if value == Integer.to_string(expected_size),
                do: :ok,
                else: {:error, :object_size_mismatch}

            nil ->
              :ok
          end

        {:error, reason} ->
          {:error, {:storage_request_failed, reason}}
      end
    end
  rescue
    error -> {:error, {:storage_request_failed, error}}
  end

  def object_exists?(_, _), do: {:error, :object_not_found}

  @impl true
  def delete_object(object_key) when is_binary(object_key) do
    with {:ok, config} <- storage_config(),
         {:ok, object_key} <- normalize_object_key(object_key),
         {:ok, _result} <-
           ExAws.S3.delete_object(config.bucket, object_key)
           |> ExAws.request(ex_aws_config(config)) do
      :ok
    else
      {:error, reason} -> {:error, reason}
    end
  rescue
    error -> {:error, error}
  end

  def delete_object(_object_key), do: {:error, :invalid_object_key}

  defp ex_aws_config(config) do
    options = [
      access_key_id: config.access_key_id,
      secret_access_key: config.secret_access_key,
      region: config.region,
      host: URI.parse(config.endpoint).host,
      scheme: "https://",
      virtual_host: true
    ]

    options =
      if is_binary(config.session_token) and config.session_token != "" do
        Keyword.put(options, :security_token, config.session_token)
      else
        options
      end

    ExAws.Config.new(:s3, options)
  end

  defp presigned_url(config, object_key) do
    s3_config = ex_aws_config(config)

    case ExAws.S3.presigned_url(
           s3_config,
           :get,
           config.bucket,
           object_key,
           expires_in: config.url_ttl_seconds,
           virtual_host: true
         ) do
      {:ok, url} -> {:ok, url}
      {:error, reason} -> {:error, {:storage_request_failed, reason}}
    end
  rescue
    error -> {:error, {:storage_request_failed, error}}
  end

  defp storage_config do
    config = Application.get_env(:godswheel, :tigris, [])

    bucket = Keyword.get(config, :bucket)
    access_key_id = Keyword.get(config, :access_key_id)
    secret_access_key = Keyword.get(config, :secret_access_key)
    endpoint = Keyword.get(config, :endpoint, @default_endpoint)
    region = Keyword.get(config, :region, @default_region)
    url_ttl_seconds = Keyword.get(config, :url_ttl_seconds, @default_url_ttl_seconds)
    session_token = Keyword.get(config, :session_token)

    cond do
      not non_empty_binary?(bucket) ->
        {:error, :storage_not_configured}

      not non_empty_binary?(access_key_id) or not non_empty_binary?(secret_access_key) ->
        {:error, :storage_not_configured}

      not valid_endpoint?(endpoint) ->
        {:error, :storage_not_configured}

      not non_empty_binary?(region) ->
        {:error, :storage_not_configured}

      not is_nil(session_token) and not non_empty_binary?(session_token) ->
        {:error, :storage_not_configured}

      not is_integer(url_ttl_seconds) or url_ttl_seconds < 1 or
          url_ttl_seconds > @max_url_ttl_seconds ->
        {:error, :storage_not_configured}

      true ->
        {:ok,
         %{
           bucket: bucket,
           access_key_id: access_key_id,
           secret_access_key: secret_access_key,
           session_token: session_token,
           endpoint: String.trim_trailing(endpoint, "/"),
           region: region,
           url_ttl_seconds: url_ttl_seconds
         }}
    end
  end

  defp normalize_object_key(object_key) do
    key = String.trim(object_key)

    cond do
      key == "" ->
        {:error, :invalid_object_key}

      String.starts_with?(key, "/") or String.contains?(key, "://") ->
        {:error, :invalid_object_key}

      String.contains?(key, ["\\", "\0"]) ->
        {:error, :invalid_object_key}

      true ->
        {:ok, key}
    end
  end

  defp valid_endpoint?(endpoint) when is_binary(endpoint) do
    uri = URI.parse(endpoint)

    uri.scheme == "https" and is_binary(uri.host) and is_nil(uri.userinfo) and
      uri.path in [nil, "", "/"] and is_nil(uri.query) and is_nil(uri.fragment)
  end

  defp valid_endpoint?(_endpoint), do: false

  defp non_empty_binary?(value), do: is_binary(value) and value != ""
end
