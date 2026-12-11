defmodule GodsWheel.Sermons.Bible.ReferenceValidator do
  @moduledoc """
  Checks scripture references against the configured Bible API without making
  the caller's workflow depend on that API being available.
  """

  defp base_url,
    do: Application.get_env(:godswheel, :bible_api_base_url, "https://api.midvash.com/v1/parse")

  @doc """
  Validates each submitted reference and returns a result for every reference.

  A reference is `verified` when the API confirms it, `invalid` when the API
  authoritatively rejects it (or its local structure is malformed), and
  `unverified` when the API cannot provide a reliable answer.
  """
  def validate(references) when is_list(references) do
    results =
      Enum.map(references, fn reference ->
        case normalize(reference) do
          {:ok, normalized} ->
            validation_result(reference, validate_remote(normalized))

          {:error, message} ->
            result(reference, "invalid", message)
        end
      end)

    {:ok, results}
  end

  def validate(_references), do: {:ok, []}

  defp validation_result(reference, :verified),
    do: result(reference, "verified", "Scripture reference verified successfully.")

  defp validation_result(reference, :invalid),
    do: result(reference, "invalid", "The scripture reference was not recognized.")

  defp validation_result(reference, :unverified),
    do: result(reference, "unverified", "Scripture validation could not be completed.")

  defp result(reference, status, message) do
    %{reference: reference, status: status, message: message}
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
        {:error, "The scripture book is required."}

      chapter < 1 or start_verse < 1 or end_verse < start_verse ->
        {:error,
         "Chapter and verses must be positive and the ending verse must not precede the starting verse."}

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
    do: {:error, "Each reference requires book, chapter, start_verse and end_verse."}

  defp validate_remote(reference) do
    request_options =
      [params: [q: reference], receive_timeout: 5_000, retry: false]
      |> Keyword.merge(Application.get_env(:godswheel, :bible_api_req_options, []))

    case Req.get(base_url(), request_options) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        if valid_response?(body), do: :verified, else: :unverified

      {:ok, %{status: status}} when status in [400, 404, 422] ->
        :invalid

      {:ok, _response} ->
        :unverified

      {:error, _reason} ->
        :unverified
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
