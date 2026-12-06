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
#     PHX_SERVER=true bin/minions start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :minions, MinionsWeb.Endpoint, server: true
end

port = String.to_integer(System.get_env("PORT", "4000"))

if config_env() != :dev do
  config :minions, MinionsWeb.Endpoint, http: [port: port]
end

# Agent notification inbox: on by default in dev, opt-in elsewhere.
# MINIONS_AGENT_NOTIFICATIONS=true or false overrides the default.
# MINIONS_AGENT_NOTIFICATIONS_DIR moves its private spool and hook helper; it must
# be outside every repository and worktree.
if config_env() != :test do
  notifications_default = if config_env() == :dev, do: "true", else: "false"

  config :minions, :agent_notifications,
    enabled: System.get_env("MINIONS_AGENT_NOTIFICATIONS", notifications_default) in ~w(1 true),
    root: System.get_env("MINIONS_AGENT_NOTIFICATIONS_DIR")
end

if config_env() == :dev do
  # Signing secrets come from the environment or from files generated once in
  # the Git-ignored .local directory, so they are never committed.
  dev_secret = fn env_var, file_name, byte_count ->
    case System.get_env(env_var) do
      value when is_binary(value) and value != "" ->
        value

      _ ->
        directory = Path.expand("../.local", __DIR__)
        path = Path.join(directory, file_name)
        File.mkdir_p!(directory)
        File.chmod!(directory, 0o700)

        case File.open(path, [:write, :exclusive, :binary]) do
          {:ok, file} ->
            File.chmod!(path, 0o600)
            IO.binwrite(file, Base.encode64(:crypto.strong_rand_bytes(byte_count)))
            File.close(file)

          {:error, :eexist} ->
            :ok
        end

        File.chmod!(path, 0o600)
        path |> File.read!() |> String.trim()
    end
  end

  dev_secret_key_base = dev_secret.("SECRET_KEY_BASE", "secret_key_base", 64)

  # Loopback only. HTTPS only, when a certificate made by mkcert is in .local/tls;
  # plain HTTP otherwise. See "Optional: use HTTPS" in README.md.
  tls_directory = Path.expand("../.local/tls", __DIR__)
  certfile = Path.join(tls_directory, "localhost.pem")
  keyfile = Path.join(tls_directory, "localhost-key.pem")

  if File.exists?(certfile) and File.exists?(keyfile) do
    config :minions, MinionsWeb.Endpoint,
      url: [host: "localhost", scheme: "https", port: port],
      https: [
        ip: {127, 0, 0, 1},
        port: port,
        cipher_suite: :strong,
        certfile: certfile,
        keyfile: keyfile
      ]
  else
    config :minions, MinionsWeb.Endpoint, http: [ip: {127, 0, 0, 1}, port: port]
  end

  config :minions, MinionsWeb.Endpoint, secret_key_base: dev_secret_key_base

  config :minions,
    token_signing_secret: dev_secret.("TOKEN_SIGNING_SECRET", "token_signing_secret", 32)

  config :ash,
    keyset_signing_secret: :crypto.mac(:hmac, :sha256, dev_secret_key_base, "ash keyset signing")

  # Reload browser tabs when matching files change.
  config :minions, MinionsWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/minions_web/router\.ex$"E,
        ~r"lib/minions_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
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

  config :minions, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :minions, MinionsWeb.Endpoint,
    # minions answers only on localhost (MinionsWeb.LocalOnly), so generated URLs,
    # such as the Linear OAuth callback, point at the loopback listener below.
    url: [host: "localhost", port: port, scheme: "http"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {127, 0, 0, 1}
    ],
    secret_key_base: secret_key_base

  config :ash,
    keyset_signing_secret:
      :crypto.mac(
        :hmac,
        :sha256,
        System.get_env("SECRET_KEY_BASE") ||
          raise("environment variable SECRET_KEY_BASE is missing"),
        "ash keyset signing"
      )

  config :minions,
    token_signing_secret:
      System.get_env("TOKEN_SIGNING_SECRET") ||
        raise("Missing environment variable `TOKEN_SIGNING_SECRET`!")

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  config :minions, Minions.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10")

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :minions, MinionsWeb.Endpoint,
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
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :minions, MinionsWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :minions, Minions.Mailer,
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
  # See https://swoosh.hexdocs.pm/Swoosh.html#module-installation for details.
end
