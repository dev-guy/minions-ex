defmodule Minions.Workflow.Repository do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "repositories"
    repo Minions.Repo
  end

  typescript do
    type_name "Repository"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true, allow_nil?: false
    attribute :remote, :string, public?: true, allow_nil?: false
    attribute :default_branch, :string, public?: true, allow_nil?: true
    # The gh account that acts for this repository's work by default.
    attribute :github_login, :string, public?: true, allow_nil?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  identities do
    identity :name, [:name]
  end
end
