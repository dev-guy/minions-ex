import Config

config :minions, Minions.Repo,
  username: System.get_env("PGUSER") || System.get_env("USER"),
  password: System.get_env("PGPASSWORD"),
  hostname: "localhost",
  port: 5499,
  database: "minions_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

# Skill forms read GitHub and git afresh in tests.
config :minions, :skill_cache_ttl_ms, 0

config :minions, token_signing_secret: "i6MHwemq1D/hzuqtN/bAaGT1A2TpMzJB"
config :bcrypt_elixir, log_rounds: 1

config :ash,
  policies: [show_policy_breakdowns?: true],
  keyset_signing_secret: "A/wxE+Yh77ovSS+EmOcow57nIPLBJzGP5RSlWrcxuNs",
  disable_async?: true

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :minions, MinionsWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "EPa8kxIb3mksY7desmfPxiq2xu5UJPMoEPFLMDepQxEr38XKnTjE7jQM2wV8UWAz",
  server: false

# In test we don't send emails
config :minions, Minions.Mailer, adapter: Swoosh.Adapters.Test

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

config :minions, Oban, testing: :manual
# Agents start immediately unless a test exercises the resize gate.
config :minions, :agent_start_timeout_ms, 0

config :minions, :directory_pr_lookup, fn _repo, _branch -> [] end

if File.exists?(Path.join(__DIR__, "database.secret.exs")) do
  import_config "database.secret.exs"
end
