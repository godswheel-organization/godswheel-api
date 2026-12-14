defmodule GodsWheel.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    redis_url = Application.fetch_env!(:godswheel, :redis_url)

    children = [
      {Redix, {redis_url, [name: GodsWheel.Redis]}},
      GodsWheelWeb.Telemetry,
      GodsWheel.Repo,
      {Oban, Application.fetch_env!(:godswheel, Oban)},
      {NatureWhistle.Supervisor, []},
      GodsWheel.Accounts.CleanupExpiredRecords,
      GodsWheel.Sermons.ProgressBuffer,
      GodsWheel.Sermons.PlaybackAnalyticsBuffer,
      GodsWheel.Sermons.UploadBatchCleanup,
      {DNSCluster, query: Application.get_env(:godswheel, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: GodsWheel.PubSub},
      # Start a worker by calling: GodsWheel.Worker.start_link(arg)
      # {GodsWheel.Worker, arg},
      # Start to serve requests, typically the last entry
      GodsWheelWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: GodsWheel.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    GodsWheelWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
