import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/godswheel start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.

redis_url =
  System.get_env("REDIS_URL") ||
    if config_env() in [:prod, :staging] do
      raise "environment variable REDIS_URL is missing"
    else
      "redis://localhost:6379"
    end

redis_uri = URI.parse(redis_url)

if redis_uri.scheme not in ["redis", "rediss"] or is_nil(redis_uri.host) do
  raise ArgumentError, "REDIS_URL must be a valid redis:// or rediss:// URL"
end

config :godswheel, redis_url: redis_url

frontend_url = System.get_env("FRONTEND_URL", "http://localhost:3000")

password_reset_token_ttl_seconds =
  String.to_integer(System.get_env("PASSWORD_RESET_TOKEN_TTL_SECONDS", "900"))

if password_reset_token_ttl_seconds <= 0 do
  raise ArgumentError, "PASSWORD_RESET_TOKEN_TTL_SECONDS must be greater than zero"
end

frontend_origins =
  System.get_env("FRONTEND_URLS", frontend_url)
  |> String.split(",")
  |> Enum.map(&String.trim/1)
  |> Enum.reject(&(&1 == ""))
  |> Enum.map(fn url ->
    uri = URI.parse(url)

    if uri.scheme not in ["http", "https"] or is_nil(uri.host) or
         not is_nil(uri.userinfo) or uri.path not in [nil, ""] or
         not is_nil(uri.query) or not is_nil(uri.fragment) do
      raise ArgumentError, "Invalid frontend origin in FRONTEND_URLS: #{url}"
    end

    default_port = if uri.scheme == "https", do: 443, else: 80
    port = if uri.port && uri.port != default_port, do: ":#{uri.port}", else: ""

    "#{uri.scheme}://#{uri.host}#{port}"
  end)
  |> Enum.uniq()

if frontend_origins == [] do
  raise ArgumentError, "FRONTEND_URLS must contain at least one valid origin"
end

config :godswheel,
  frontend_url: frontend_url,
  frontend_origins: frontend_origins,
  verification_resend_cooldown_seconds:
    String.to_integer(System.get_env("VERIFICATION_RESEND_COOLDOWN_SECONDS", "60")),
  password_reset_token_ttl_seconds: password_reset_token_ttl_seconds

if config_env() in [:prod, :staging] do
  dashboard_username =
    System.get_env("DASHBOARD_USERNAME") ||
      raise "environment variable DASHBOARD_USERNAME is missing"

  dashboard_password =
    System.get_env("DASHBOARD_PASSWORD") ||
      raise "environment variable DASHBOARD_PASSWORD is missing"

  if byte_size(dashboard_password) < 32 do
    raise "DASHBOARD_PASSWORD must contain at least 32 bytes"
  end

  config :godswheel, :dashboard_auth,
    username: dashboard_username,
    password: dashboard_password

  slack_webhook_url =
    System.get_env("NATURE_WHISTLE_SLACK_WEBHOOK_URL") ||
      raise "environment variable NATURE_WHISTLE_SLACK_WEBHOOK_URL is missing"

  config :nature_whistle,
    notifiers_config: [
      %{name: :console, service: :console, config: %{}},
      %{
        name: :slack_primary,
        service: :slack,
        config: %{webhook_url: slack_webhook_url}
      }
    ],
    default_notifiers: [:console, :slack_primary],
    packs: [
      {:beam,
       thresholds: [
         memory: 536_870_912,
         process_memory: false,
         ets_memory: false,
         binary_memory: false,
         process_count: 10_000,
         atom_count: 500_000,
         port_count: 1_000,
         run_queue: 2
       ]},
      {:ecto,
       repo: GodsWheel.Repo,
       thresholds: [
         slow_query: 1_000,
         slow_queue: 150,
         slow_db_execution: 500,
         slow_decode: 150,
         slow_encode: 150
       ]},
      {:oban,
       thresholds: [
         slow_job: 10_000,
         slow_queue: 2_000
       ],
       failure_detection: [
         failures: 5,
         within_ms: 300_000
       ]}
    ],
    alerts: [
      %{
        id: :repeated_dashboard_auth_failures,
        event: [:godswheel, :dashboard, :authentication, :failure],
        condition:
          {:aggregate,
           [
             key: fn _metadata -> :dashboard end,
             failures: 5,
             within_ms: 60_000
           ]},
        alert_message:
          "🚨 Repeated failed authentication attempts detected on the Godswheel LiveDashboard (%{value} failures within 60 seconds).",
        calm_message: "✅ Repeated dashboard authentication failures have subsided.",
        notifiers: [:console, :slack_primary]
      }
    ]

  jwt_secret =
    System.get_env("JWT_SECRET") ||
      raise "environment variable JWT_SECRET is missing. Generate one with: mix phx.gen.secret"

  if byte_size(jwt_secret) < 32 do
    raise "JWT_SECRET must contain at least 32 bytes"
  end

  config :godswheel, :jwt_secret, jwt_secret

  smtp_username =
    System.get_env("SMTP_USERNAME") ||
      raise "environment variable SMTP_USERNAME is missing"

  smtp_password =
    System.get_env("SMTP_PASSWORD") ||
      raise "environment variable SMTP_PASSWORD is missing"

  config :godswheel, GodsWheel.Mailer,
    adapter: Swoosh.Adapters.SMTP,
    relay: "smtp.gmail.com",
    username: smtp_username,
    password: smtp_password,
    port: 587,
    tls: :always,
    auth: :always,
    tls_options: [
      versions: [:"tlsv1.2", :"tlsv1.3"],
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: ~c"smtp.gmail.com",
      depth: 99,
      customize_hostname_check: [
        match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
      ]
    ]

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  ca_cert_path = "/tmp/godswheel-ca.crt"

  ca_cert =
    System.fetch_env!("DATABASE_CA_CERT_BASE64")
    |> Base.decode64!()

  File.write!(ca_cert_path, ca_cert)
  File.chmod!(ca_cert_path, 0o644)

  config :godswheel, GodsWheel.Repo,
    ssl: [
      verify: :verify_peer,
      cacertfile: ca_cert_path
    ],
    url: database_url,
    idle_interval: :timer.hours(24),
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || raise "environment variable PHX_HOST is missing"

  config :godswheel, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :godswheel, GodsWheelWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      ip: {0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :godswheel, GodsWheelWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider and better support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :godswheel, GodsWheelWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :godswheel, GodsWheel.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details...
end

config :godswheel, :storage_adapter, GodsWheel.Storage.Tigris

sermon_upload_cleanup_interval_ms =
  String.to_integer(System.get_env("SERMON_UPLOAD_CLEANUP_INTERVAL_MS", "3600000"))

sermon_upload_batch_retention_days =
  String.to_integer(System.get_env("SERMON_UPLOAD_BATCH_RETENTION_DAYS", "7"))

if sermon_upload_cleanup_interval_ms <= 0 or sermon_upload_batch_retention_days <= 0 do
  raise ArgumentError, "sermon upload cleanup interval and retention must be greater than zero"
end

config :godswheel,
  sermon_upload_cleanup_interval_ms: sermon_upload_cleanup_interval_ms,
  sermon_upload_batch_retention_days: sermon_upload_batch_retention_days

config :godswheel,
  sermon_progress_flush_interval_ms:
    String.to_integer(System.get_env("SERMON_PROGRESS_FLUSH_INTERVAL_MS", "200000"))

playback_analytics_flush_interval_ms =
  String.to_integer(System.get_env("SERMON_PLAYBACK_ANALYTICS_FLUSH_INTERVAL_MS", "60000"))

if playback_analytics_flush_interval_ms <= 0 do
  raise ArgumentError, "SERMON_PLAYBACK_ANALYTICS_FLUSH_INTERVAL_MS must be greater than zero"
end

config :godswheel,
  sermon_playback_analytics_flush_interval_ms: playback_analytics_flush_interval_ms

config :godswheel, :tigris,
  bucket: System.get_env("TIGRIS_BUCKET"),
  access_key_id: System.get_env("AWS_ACCESS_KEY_ID"),
  secret_access_key: System.get_env("AWS_SECRET_ACCESS_KEY"),
  session_token: System.get_env("AWS_SESSION_TOKEN"),
  endpoint: System.get_env("TIGRIS_ENDPOINT", "https://t3.storage.dev"),
  region: System.get_env("AWS_REGION", "auto"),
  url_ttl_seconds: String.to_integer(System.get_env("AUDIO_URL_TTL_SECONDS", "14400"))

if System.get_env("PHX_SERVER") do
  config :godswheel, GodsWheelWeb.Endpoint, server: true
end

config :godswheel, GodsWheelWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

config :godswheel,
       :bible_api_base_url,
       System.get_env("BIBLE_API_BASE_URL", "https://api.midvash.com/v1/parse")
