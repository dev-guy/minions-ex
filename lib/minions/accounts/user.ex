defmodule Minions.Accounts.User do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication]

  postgres do
    table "users"
    repo Minions.Repo
  end

  authentication do
    add_ons do
      log_out_everywhere do
        apply_on_password_change? true
      end
    end

    tokens do
      enabled? true
      token_resource Minions.Accounts.Token
      signing_secret Minions.Secrets
      store_all_tokens? true
      require_token_presence_for_authentication? true
    end

    strategies do
      password :password do
        identity_field :username
        hashed_password_field :hashed_password
        registration_enabled? false
        sign_in_tokens_enabled? false
      end

      remember_me :remember_me
    end
  end

  actions do
    defaults [:read]

    update :update_profile do
      accept [:first_name, :last_name, :idle_timeout_minutes]
    end

    update :update_terminal_settings do
      accept [:terminal_font_family, :terminal_font_size]
    end

    update :update_fullscreen do
      accept [:fullscreen_harnesses]
    end

    read :get_by_subject do
      description "Get a user by the subject claim in a JWT"
      argument :subject, :string, allow_nil?: false
      get? true
      prepare AshAuthentication.Preparations.FilterBySubject
    end

    read :get_by_email do
      description "Looks up a user by their email"
      get_by :email
    end

    create :create_user do
      accept [:username, :email, :first_name, :last_name, :admin]
      validate present(:username)

      argument :password, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 12, max_length: 72, trim?: false]

      validate byte_size(:password, min: 12, max: 72)
      change {AshAuthentication.Strategy.Password.HashPasswordChange, strategy_name: :password}
    end

    update :set_password do
      accept []
      require_atomic? false

      argument :password, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 12, max_length: 72, trim?: false]

      validate byte_size(:password, min: 12, max: 72)
      change {AshAuthentication.Strategy.Password.HashPasswordChange, strategy_name: :password}
    end
  end

  policies do
    policy action([:create_user, :set_password, :read]) do
      authorize_if actor_attribute_equals(:admin, true)
    end

    policy action([:update_profile, :update_terminal_settings, :update_fullscreen]) do
      authorize_if expr(id == ^actor(:id))
    end

    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :username, :ci_string,
      public?: true,
      constraints: [max_length: 120, match: ~r/^[a-zA-Z0-9][a-zA-Z0-9_.@+-]*$/]

    attribute :hashed_password, :string, sensitive?: true
    attribute :admin, :boolean, allow_nil?: false, default: false, public?: true
    attribute :first_name, :string, public?: true, constraints: [max_length: 80]
    attribute :last_name, :string, public?: true, constraints: [max_length: 80]

    attribute :terminal_font_family, :string,
      allow_nil?: false,
      default: "MesloLGS NF",
      constraints: [max_length: 80, match: ~r/^[\p{L}\p{N}][\p{L}\p{N} ._-]*$/u]

    attribute :terminal_font_size, :integer,
      allow_nil?: false,
      default: 13,
      constraints: [min: 10, max: 32]

    # Whether each agent runs fullscreen instead of inline, where its output stays in
    # tmux history.
    # Keys of the harnesses whose last launch was fullscreen; each prefills the next.
    attribute :fullscreen_harnesses, {:array, :string}, allow_nil?: false, default: []

    # Minutes without keyboard or pointer input before this user is signed out; nil
    # uses the installation's default. SessionSettings caps it at its maximum.
    attribute :idle_timeout_minutes, :integer, constraints: [min: 5, max: 1440]

    attribute :email, :ci_string do
      public? true
    end
  end

  identities do
    identity :unique_username, [:username]
    identity :unique_email, [:email]
  end
end
