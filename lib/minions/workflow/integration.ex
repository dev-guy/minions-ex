defmodule Minions.Workflow.Integration do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "integrations"
    repo Minions.Repo
  end

  typescript do
    type_name "Integration"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true, allow_nil?: false
    attribute :status, :string, public?: true, allow_nil?: false, default: "disconnected"
    attribute :error, :string, public?: true, allow_nil?: true
    attribute :synced_at, :utc_datetime_usec, public?: true, allow_nil?: true
    # Linear only: the workspace slug in ticket URLs, such as "acme" in linear.app/acme.
    attribute :workspace, :string, public?: true, allow_nil?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  identities do
    identity :name, [:name]
  end
end
