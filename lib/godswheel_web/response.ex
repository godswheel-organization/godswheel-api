defmodule GodsWheelWeb.Response do
  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]

  def success(data, meta \\ nil) do
    payload = %{success: true, data: data}

    payload =
      if is_nil(meta) do
        payload
      else
        Map.put(payload, :meta, meta)
      end

    camelize_keys(payload)
  end

  def error(code, message, details \\ nil) do
    %{
      success: false,
      error: %{
        code: code,
        message: message,
        details: details
      }
    }
    |> camelize_keys()
  end

  def validation_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r/%{(\w+)}/, message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end

  @doc """
  Builds a client-facing validation error from a changeset.

  Known association failures receive domain-specific codes and messages. Other
  validation failures identify the first invalid field and retain all field
  errors in `details`.
  """
  def changeset_error(
        changeset,
        fallback_code \\ "validation_error",
        fallback_message \\ "The submitted data is invalid."
      ) do
    fields = validation_errors(changeset)

    case first_field_error(fields) do
      {:speaker_id, _messages} ->
        {"invalid_speaker", "The specified speaker does not exist.", %{fields: fields}}

      {:category_ids, _messages} ->
        {"invalid_categories", "One or more category IDs do not exist.", %{fields: fields}}

      {field, messages} ->
        field_name = field |> Atom.to_string() |> Macro.underscore() |> String.replace("_", " ")
        reason = messages |> List.first() |> to_string()
        {fallback_code, "The #{field_name} #{reason}.", %{fields: fields}}

      nil ->
        {fallback_code, fallback_message, %{fields: fields}}
    end
  end

  def send_validation_errors(conn, fields, message \\ nil) when is_map(fields) do
    message = message || validation_message(fields)

    send_error(
      conn,
      :unprocessable_entity,
      "validation_error",
      message,
      %{fields: fields}
    )
  end

  defp validation_message(fields) do
    summary =
      Enum.map_join(fields, "; ", fn {field, messages} ->
        "#{field}: #{Enum.join(List.wrap(messages), ", ")}"
      end)

    if summary == "", do: "Validation failed.", else: "Validation failed: #{summary}."
  end

  def send_changeset_error(
        conn,
        status,
        changeset,
        fallback_code \\ "validation_error",
        fallback_message \\ "The submitted data is invalid."
      ) do
    {code, message, details} = changeset_error(changeset, fallback_code, fallback_message)
    send_error(conn, status, code, message, details)
  end

  defp first_field_error(fields) do
    Enum.find_value([:speaker_id, :category_ids], fn field ->
      case Map.fetch(fields, field) do
        {:ok, messages} -> {field, messages}
        :error -> nil
      end
    end) || Enum.at(fields, 0)
  end

  def send_success(conn, status, data, meta \\ nil) do
    conn
    |> put_status(status)
    |> json(success(data, meta))
  end

  def send_error(conn, status, code, message, details \\ nil) do
    conn
    |> put_status(status)
    |> json(error(code, message, details))
  end

  defp camelize_keys(%_{} = struct), do: struct

  defp camelize_keys(map) when is_map(map) do
    Map.new(map, fn {key, value} ->
      {camelize_key(key), camelize_keys(value)}
    end)
  end

  defp camelize_keys(list) when is_list(list), do: Enum.map(list, &camelize_keys/1)
  defp camelize_keys(value), do: value

  defp camelize_key(key) when is_atom(key), do: key |> Atom.to_string() |> camelize_key()

  defp camelize_key(key) when is_binary(key) do
    if String.contains?(key, [".", "[", "]"]) do
      Regex.split(~r/([.\[\]])/, key, include_captures: true, trim: false)
      |> Enum.map_join(&camelize_key_segment/1)
    else
      camelize_key_segment(key)
    end
  end

  defp camelize_key(key), do: key

  defp camelize_key_segment(""), do: ""

  defp camelize_key_segment(segment) when segment in [".", "[", "]"], do: segment

  defp camelize_key_segment(segment) do
    camelized = Macro.camelize(segment)
    String.downcase(String.first(camelized)) <> String.slice(camelized, 1..-1//1)
  end

end
