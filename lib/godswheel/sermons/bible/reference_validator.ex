defmodule GodsWheel.Sermons.Bible.ReferenceValidator do
  @moduledoc "Validates submitted scripture references against the configured Bible API."

  defp base_url,
    do: Application.get_env(:godswheel, :bible_api_base_url, "https://api.midvash.com/v1/parse")

  def validate(references) when is_list(references) do
    Enum.reduce_while(references, :ok, fn reference, :ok ->
      with {:ok, normalized} <- normalize(reference),
           :ok <- validate_remote(normalized) do
        {:cont, :ok}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp normalize(%{
         "book" => book,
         "chapter" => chapter,
         "start_verse" => start_verse,
         "end_verse" => end_verse
       })
       when is_binary(book) and is_integer(chapter) and is_integer(start_verse) and
              is_integer(end_verse) do
    cond do
      String.trim(book) == "" ->
        {:error, {:invalid_scripture, "book is required"}}

      chapter < 1 or start_verse < 1 or end_verse < start_verse ->
        {:error,
         {:invalid_scripture,
          "chapter and verses must be positive and end_verse must not precede start_verse"}}

      true ->
        verse_reference =
          if start_verse == end_verse do
            Integer.to_string(start_verse)
          else
            "#{start_verse}-#{end_verse}"
          end

        {:ok, "#{String.trim(book)} #{chapter}:#{verse_reference}"}
    end
  end

  defp normalize(_),
    do:
      {:error,
       {:invalid_scripture, "each reference requires book, chapter, start_verse and end_verse"}}

  defp validate_remote(reference) do
    request_options =
      [params: [q: reference], receive_timeout: 5_000, retry: false]
      |> Keyword.merge(Application.get_env(:godswheel, :bible_api_req_options, []))

    case Req.get(base_url(), request_options) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        if valid_response?(body), do: :ok, else: {:error, {:invalid_scripture, reference}}

      {:ok, %{status: status}} when status in 400..499 ->
        {:error, {:invalid_scripture, reference}}

      {:ok, _response} ->
        {:error, :bible_api_unavailable}

      {:error, _reason} ->
        {:error, :bible_api_unavailable}
    end
  end

  # Midvash v1 wraps successful parse results in a `data` object.
  defp valid_response?(%{"data" => data}) when is_map(data) do
    is_binary(data["book_slug"]) and data["book_slug"] != "" and
      is_integer(data["chapter"]) and data["chapter"] > 0 and
      is_integer(data["verse_start"]) and data["verse_start"] > 0 and
      is_integer(data["verse_end"]) and data["verse_end"] >= data["verse_start"]
  end

  # Retain compatibility with previously supported response shapes.
  defp valid_response?(%{"valid" => true}), do: true
  defp valid_response?(%{"success" => true}), do: true
  defp valid_response?(%{"reference" => reference}) when is_binary(reference), do: true
  defp valid_response?(_), do: false
end
