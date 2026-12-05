defmodule Minions.Workflow.Credential do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshCloak]

  postgres do
    table "credentials"
    repo Minions.Repo
  end

  cloak do
    vault(Minions.Vault)
    attributes([:client_secret])
    decrypt_by_default([:client_secret])
  end

  actions do
    defaults [
      :read,
      create: [:name, :client_id, :client_secret],
      update: [:name, :client_id, :client_secret]
    ]
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, allow_nil?: false
    attribute :client_id, :string, allow_nil?: false
    attribute :client_secret, :string, sensitive?: true
  end

  identities do
    identity :name, [:name]
  end
end
