defmodule GodsWheelWeb.Sermon.SermonJSON do
  def index(%{entries: entries, meta: meta}) do
    GodsWheelWeb.Response.success(
      Enum.map(entries, &sermon_summary/1),
      meta
    )
  end

  def show(sermon), do: GodsWheelWeb.Response.success(sermon(sermon))

  def categories(%{entries: entries, meta: meta}) do
    GodsWheelWeb.Response.success(
      Enum.map(entries, &category/1),
      meta
    )
  end

  def speakers(%{entries: entries, meta: meta}) do
    GodsWheelWeb.Response.success(
      Enum.map(entries, &speaker/1),
      meta
    )
  end

  def category_resource(category), do: GodsWheelWeb.Response.success(category(category))
  def speaker_resource(speaker), do: GodsWheelWeb.Response.success(speaker(speaker))

  defp sermon_summary(sermon) do
    %{
      id: sermon.id,
      title: sermon.title,
      slug: sermon.slug,
      thumbnail_url: sermon.thumbnail_url,
      duration_seconds: sermon.duration_seconds,
      published_at: sermon.published_at,
      speaker: speaker_summary(sermon.speaker),
      categories: Enum.map(sermon.categories, &category_summary/1)
    }
  end

  defp sermon(sermon) do
    %{
      id: sermon.id,
      title: sermon.title,
      slug: sermon.slug,
      description: sermon.description,
      source: sermon.source,
      audio_url: sermon.audio_url,
      thumbnail_url: sermon.thumbnail_url,
      scriptures: Enum.map(sermon.scriptures, &scripture/1),
      duration_seconds: sermon.duration_seconds,
      language: sermon.language,
      published_at: sermon.published_at,
      speaker: speaker(sermon.speaker),
      categories: Enum.map(sermon.categories, &category/1)
    }
  end

  defp scripture(scripture) do
    %{
      id: scripture.id,
      book: scripture.book,
      chapter: scripture.chapter,
      start_verse: scripture.start_verse,
      end_verse: scripture.end_verse,
      reference: scripture_reference(scripture)
    }
  end

  defp scripture_reference(scripture) do
    reference = "#{scripture.book} #{scripture.chapter}:#{scripture.start_verse}"

    if scripture.end_verse > scripture.start_verse do
      reference <> "-#{scripture.end_verse}"
    else
      reference
    end
  end

  defp category_summary(category) do
    %{
      id: category.id,
      name: category.name,
      slug: category.slug
    }
  end

  defp category(category) do
    %{
      id: category.id,
      name: category.name,
      slug: category.slug,
      description: category.description
    }
  end

  defp speaker_summary(speaker) do
    %{
      id: speaker.id,
      name: speaker.name,
      affiliation: speaker.affiliation
    }
  end

  defp speaker(speaker) do
    %{
      id: speaker.id,
      name: speaker.name,
      bio: speaker.bio,
      affiliation: speaker.affiliation,
      image_url: speaker.image_url
    }
  end
end
