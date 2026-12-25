import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :ndr_rescue, NdrRescue.Repo,
  username: System.get_env("POSTGRES_USER", "postgres"),
  password: System.get_env("POSTGRES_PASSWORD", "postgres"),
  hostname: System.get_env("DB_HOST", "localhost"),
  database:
    "#{System.get_env("POSTGRES_DB", "ndr_rescue")}_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :ndr_rescue, NdrRescueWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "HxV+a/3E6n2vyR9KQaUj0DUYwnGph3SgGfs1uoaxdwaRdNrbu2OVfPrSZellO8Zt",
  server: false

# In test we don't send emails
config :ndr_rescue, NdrRescue.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# TMS client under test: no network (Req.Test plug), non-secret fixture key,
# fast bounded backoff so retries are deterministic. HTTP stubs live in
# test/ndr_rescue/tms/. Tests may still override anything per call.
config :ndr_rescue,
  tms_adapter: NdrRescue.Tms.Http,
  tms_base_url: "http://tms.test",
  tms_api_key: "test-key",
  tms_req_opts: [plug: {Req.Test, :tms_http}],
  tms_max_attempts: 4,
  tms_backoff_base_ms: 1,
  tms_rate: {30, 60_000}
