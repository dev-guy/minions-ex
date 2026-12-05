defmodule Minions.Workflow.Model do
  @moduledoc "A model name offered when choosing a model; reasoning effort is chosen separately."

  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "models"
    repo Minions.Repo

    references do
      reference :vendor, on_delete: :delete
    end
  end

  typescript do
    type_name "Model"
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      prepare build(sort: [name: :asc])
    end

    create :create do
      primary? true
      accept [:name, :vendor_id]
    end
  end

  attributes do
    uuid_primary_key :id, public?: true

    attribute :name, :string,
      public?: true,
      allow_nil?: false,
      constraints: [trim?: true, match: ~r/^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,119}$/]

    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :vendor, Minions.Workflow.ModelVendor, allow_nil?: false, public?: true
  end

  identities do
    identity :unique_name, [:name], message: "This model is already in the list."
  end
end
