defmodule GodsWheelWeb.Sermon.SermonReportJSON do
  def index(%{entries: entries, meta: meta}) do
    GodsWheelWeb.Response.success(Enum.map(entries, &report/1), meta)
  end

  def show(report), do: GodsWheelWeb.Response.success(report(report))

  def report(report) do
    %{
      id: report.id,
      description: report.description,
      status: report.status,
      inserted_at: report.inserted_at,
      updated_at: report.updated_at,
      sermon: %{
        id: report.sermon.id,
        title: report.sermon.title,
        slug: report.sermon.slug
      },
      user: %{
        id: report.user.id,
        full_name: report.user.full_name,
        email: report.user.email
      }
    }
  end
end
