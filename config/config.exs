# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

git_head = fn format ->
  case System.find_executable("git") do
    nil ->
      "unknown"

    git ->
      case System.cmd(git, ["log", "-1", "--format=" <> format, "HEAD"],
             cd: Path.expand("..", __DIR__),
             stderr_to_stdout: true
           ) do
        {value, 0} -> String.trim(value)
        _ -> "unknown"
      end
  end
end

config :minions, :app_name, "minions"
config :minions, :commit_hash, System.get_env("MINIONS_COMMIT_SHA") || git_head.("%H")
config :minions, :commit_time, System.get_env("MINIONS_COMMIT_TIME") || git_head.("%cI")

config :ash_typescript,
  manifest: Minions.AshTypescriptManifest,
  output_file: "assets/js/ash_rpc.ts",
  run_endpoint: "/rpc/run",
  validate_endpoint: "/rpc/validate",
  input_field_formatter: :camel_case,
  output_field_formatter: :camel_case,
  require_tenant_parameters: false,
  generate_zod_schemas: false,
  generate_phx_channel_rpc_actions: false,
  generate_validation_functions: true,
  zod_import_path: "zod",
  zod_schema_suffix: "ZodSchema",
  generate_valibot_schemas: false,
  valibot_import_path: "valibot",
  valibot_schema_suffix: "ValibotSchema",
  phoenix_import_path: "phoenix"

# These enable behaviors that will become the default in the next major
# version of Ash. Setting them now opts your application into the new
# behavior and ensures a seamless upgrade. See the backwards compatibility
# guide for an explanation of each setting:
# https://hexdocs.pm/ash/backwards-compatibility-config.html
config :ash,
  allow_forbidden_field_for_relationships_by_default: true,
  include_embedded_source_by_default?: false,
  show_keysets_for_all_actions?: false,
  default_page_type: :keyset,
  policies: [no_filter_static_forbidden_reads?: false],
  keep_read_action_loads_when_loading?: false,
  default_actions_require_atomic?: true,
  read_action_after_action_hooks_in_order?: true,
  bulk_actions_default_to_errors?: true,
  transaction_rollback_on_error?: true,
  redact_sensitive_values_in_errors?: true,
  default_string_length_count: :codepoints,
  infer_generic_action_reactors?: false,
  many_to_many_destroy_destination_on_match?: true,
  known_types: [AshPostgres.Timestamptz, AshPostgres.TimestamptzUsec]

config :spark,
  formatter: [
    remove_parens?: true,
    "Ash.Resource": [
      section_order: [
        :postgres,
        :admin,
        :authentication,
        :token,
        :user_identity,
        :resource,
        :code_interface,
        :actions,
        :policies,
        :pub_sub,
        :preparations,
        :changes,
        :validations,
        :multitenancy,
        :attributes,
        :relationships,
        :calculations,
        :aggregates,
        :identities
      ]
    ],
    "Ash.Domain": [
      section_order: [:admin, :resources, :policies, :authorization, :domain, :execution]
    ]
  ]

config :minions,
  generators: [timestamp_type: :utc_datetime],
  ash_domains: [Minions.Accounts, Minions.Workflow],
  ecto_repos: [Minions.Repo]

# Configure the endpoint
config :minions, MinionsWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: MinionsWeb.ErrorHTML, json: MinionsWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Minions.PubSub,
  live_view: [signing_salt: "SFohnI3D"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :minions, Minions.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  minions: [
    args:
      ~w(js/index.tsx js/app.js --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/* --alias:@=. --loader:.md=text --splitting --format=esm),
    cd: Path.expand("../assets", __DIR__),
    env: %{
      "NODE_PATH" =>
        Enum.join(
          [
            Path.expand("../deps", __DIR__),
            Path.expand(Mix.Project.build_path()),
            Path.expand("../_build/dev", __DIR__)
          ],
          ":"
        )
    }
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  minions: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{
      "NODE_PATH" =>
        Enum.join(
          [
            Path.expand("../deps", __DIR__),
            Path.expand(Mix.Project.build_path()),
            Path.expand("../_build/dev", __DIR__)
          ],
          ":"
        )
    }
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
config :phoenix, :filter_parameters, [
  "password",
  "secret",
  "token",
  "code",
  "clientSecret",
  "client_secret",
  "apiKey",
  "api_key"
]

config :minions, Oban,
  repo: Minions.Repo,
  # :sync only drains legacy jobs, forwarding them to the dedicated queues.
  queues: [
    ticket_sync: 1,
    github_sync: 1,
    directory_scans: 1,
    harness_usage: 1,
    sync: 1,
    review_checks: 1
  ],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 86_400},
    # Rescues jobs left executing by a node that stopped mid-run.
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(60)},
    {Oban.Plugins.Cron,
     crontab: [
       {"* * * * *", Minions.Integrations.RefreshScheduler},
       {"*/15 * * * *", Minions.Integrations.ReviewRecheckWorker}
     ]}
  ]

import_config "#{config_env()}.exs"
