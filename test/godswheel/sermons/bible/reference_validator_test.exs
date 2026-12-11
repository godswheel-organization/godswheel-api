defmodule GodsWheel.Sermons.Bible.ReferenceValidatorTest do
  use ExUnit.Case, async: false

  alias GodsWheel.Sermons.Bible.ReferenceValidator

  setup do
    previous_base_url = Application.get_env(:godswheel, :bible_api_base_url)
    previous_req_options = Application.get_env(:godswheel, :bible_api_req_options)

    Application.put_env(:godswheel, :bible_api_base_url, "https://bible-api.test/v1/parse")
    Application.put_env(:godswheel, :bible_api_req_options, plug: {Req.Test, __MODULE__})

    on_exit(fn ->
      restore_env(:bible_api_base_url, previous_base_url)
      restore_env(:bible_api_req_options, previous_req_options)
    end)

    :ok
  end

  test "marks a single verse from the Midvash v1 data envelope as verified" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, params, conn} = Plug.Conn.fetch_query_params(conn)
      assert params["q"] == "Hebrews 1:1"

      Plug.Conn.resp(
        conn,
        200,
        Jason.encode!(%{
          data: %{
            book_slug: "hebrews",
            chapter: 1,
            verse_start: 1,
            verse_end: 1,
            version: "kjv"
          }
        })
      )
    end)

    assert {:ok, [%{status: "verified", reference: reference}]} =
             ReferenceValidator.validate([scripture(1, 1)])

    assert reference == scripture(1, 1)
  end

  test "marks a verse range from the Midvash v1 data envelope as verified" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, params, conn} = Plug.Conn.fetch_query_params(conn)
      assert params["q"] == "Hebrews 1:1-12"

      Plug.Conn.resp(
        conn,
        200,
        Jason.encode!(%{
          data: %{
            book_slug: "hebrews",
            chapter: 1,
            verse_start: 1,
            verse_end: 12,
            version: "kjv"
          }
        })
      )
    end)

    assert {:ok, [%{status: "verified"}]} =
             ReferenceValidator.validate([scripture(1, 12)])
  end

  test "marks a client error as invalid without failing validation" do
    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.resp(conn, 400, Jason.encode!(%{error: %{code: "INVALID_REFERENCE"}}))
    end)

    assert {:ok, [%{status: "invalid", message: message}]} =
             ReferenceValidator.validate([scripture(1, 1)])

    assert message =~ "not recognized"
  end

  test "marks a server error as unverified without failing validation" do
    Req.Test.stub(__MODULE__, fn conn -> Plug.Conn.resp(conn, 503, "unavailable") end)

    assert {:ok, [%{status: "unverified"}]} =
             ReferenceValidator.validate([scripture(1, 1)])
  end

  test "marks a malformed successful response as unverified" do
    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.resp(conn, 200, Jason.encode!(%{data: %{book_slug: "hebrews"}}))
    end)

    assert {:ok, [%{status: "unverified"}]} =
             ReferenceValidator.validate([scripture(1, 1)])
  end

  test "marks malformed local reference data invalid without calling the API" do
    assert {:ok, [%{status: "invalid"}]} =
             ReferenceValidator.validate([%{"book" => "Hebrews"}])
  end

  test "continues validating remaining references after an invalid reference" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, params, conn} = Plug.Conn.fetch_query_params(conn)

      if params["q"] == "Johan 3:16" do
        Plug.Conn.resp(conn, 400, Jason.encode!(%{error: %{code: "INVALID_REFERENCE"}}))
      else
        Plug.Conn.resp(
          conn,
          200,
          Jason.encode!(%{
            data: %{
              book_slug: "john",
              chapter: 3,
              verse_start: 16,
              verse_end: 16
            }
          })
        )
      end
    end)

    assert {:ok, [%{status: "invalid"}, %{status: "verified"}]} =
             ReferenceValidator.validate([
               %{"book" => "Johan", "chapter" => 3, "start_verse" => 16, "end_verse" => 16},
               %{"book" => "John", "chapter" => 3, "start_verse" => 16, "end_verse" => 16}
             ])
  end

  defp scripture(start_verse, end_verse) do
    %{
      "book" => "Hebrews",
      "chapter" => 1,
      "start_verse" => start_verse,
      "end_verse" => end_verse
    }
  end

  defp restore_env(key, nil), do: Application.delete_env(:godswheel, key)
  defp restore_env(key, value), do: Application.put_env(:godswheel, key, value)
end
