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

  test "accepts a single verse from the Midvash v1 data envelope" do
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

    assert :ok = ReferenceValidator.validate([scripture(1, 1)])
  end

  test "accepts a verse range from the Midvash v1 data envelope" do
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

    assert :ok = ReferenceValidator.validate([scripture(1, 12)])
  end

  test "rejects a successful response with malformed parse data" do
    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.resp(conn, 200, Jason.encode!(%{data: %{book_slug: "hebrews"}}))
    end)

    assert {:error, {:invalid_scripture, "Hebrews 1:1"}} =
             ReferenceValidator.validate([scripture(1, 1)])
  end

  test "treats a client error as an invalid scripture reference" do
    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.resp(conn, 400, Jason.encode!(%{error: %{code: "INVALID_REFERENCE"}}))
    end)

    assert {:error, {:invalid_scripture, "Hebrews 1:1"}} =
             ReferenceValidator.validate([scripture(1, 1)])
  end

  test "treats a server error as an unavailable Bible API" do
    Req.Test.stub(__MODULE__, fn conn -> Plug.Conn.resp(conn, 503, "unavailable") end)

    assert {:error, :bible_api_unavailable} =
             ReferenceValidator.validate([scripture(1, 1)])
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
