defmodule Minions.Workflow.LinearConnection do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshCloak],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "linear_connections"
    repo Minions.Repo
  end

  cloak do
    vault(Minions.Vault)
    attributes([:access_token, :refresh_token, :api_key])
    decrypt_by_default([:access_token, :refresh_token])
  end

  actions do
    defaults [
      :read,
      create: [
        :user_id,
        :auth_type,
        :api_key,
        :access_token,
        :refresh_token,
        :expires_at,
        :status,
        :error,
        :synced_at
      ],
      update: [
        :auth_type,
        :api_key,
        :access_token,
        :refresh_token,
        :expires_at,
        :status,
        :error,
        :synced_at
      ]
    ]
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(user_id == ^actor(:id))
    end

    policy action_type([:create, :update]) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :auth_type, :string,
      allow_nil?: false,
      default: "oauth",
      constraints: [match: ~r/\A(oauth|api_key)\z/]

    attribute :api_key, :string, sensitive?: true
    attribute :access_token, :string, sensitive?: true
    attribute :refresh_token, :string, sensitive?: true
    attribute :expires_at, :utc_datetime_usec
    attribute :status, :string, default: "connected", allow_nil?: false
    attribute :error, :string
    attribute :synced_at, :utc_datetime_usec
  end

  relationships do
    belongs_to :user, Minions.Accounts.User, allow_nil?: false
  end

  identities do
    identity :user, [:user_id]
  end
end
