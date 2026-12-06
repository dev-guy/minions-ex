import Config

config :minions, Minions.Repo,
  username: System.get_env("PGUSER") || System.get_env("USER"),
  password: System.get_env("PGPASSWORD"),
  hostname: "localhost",
  port: 5499,
  database: "minions_dev",
  show_sensitive_data_on_connection_error: false,
  pool_size: 10

config :ash, policies: [show_policy_breakdowns?: true]

# For development, we disable any cache and enable
# debugging and code reloading.
#
# The watchers configuration can be used to run external
# watchers to your application. For example, we can use it
# to bundle .js and .css sources.
#
# The HTTP or HTTPS listener is configured in config/runtime.exs.
config :minions, MinionsWeb.Endpoint,
  check_origin: false,
  code_reloader: true,
  debug_errors: true,
  watchers: [
    esbuild: {Esbuild, :install_and_run, [:minions, ~w(--sourcemap=inline --watch)]},
    tailwind: {Tailwind, :install_and_run, [:minions, ~w(--watch)]}
  ]

# Enable dev routes for dashboard and mailbox
config :minions, dev_routes: true

# Do not include metadata nor timestamps in development logs
config :logger, :default_formatter, format: "[$level] $message\n"

# Set a higher stacktrace during development. Avoid configuring such
# in production as building large stacktraces may be expensive.
config :phoenix, :stacktrace_depth, 20

# Initialize plugs at runtime for faster development compilation
config :phoenix, :plug_init_mode, :runtime

config :phoenix_live_view,
  # Include debug annotations and locations in rendered markup.
  # Changing this configuration will require mix clean and a full recompile.
  debug_heex_annotations: true,
  debug_attributes: true,
  # Enable helpful, but potentially expensive runtime checks
  enable_expensive_runtime_checks: true

# Disable swoosh api client as it is only required for production adapters.
config :swoosh, :api_client, false

if File.exists?(Path.join(__DIR__, "database.secret.exs")) do
  import_config "database.secret.exs"
end
