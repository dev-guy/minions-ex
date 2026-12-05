defmodule Minions.Workflow.ModelVendor do
  @moduledoc "A company whose models a harness can run, such as OpenAI or Anthropic."

  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "model_vendors"
    repo Minions.Repo
  end

  typescript do
    type_name "ModelVendor"
  end

  actions do
    # Vendors are seeded by migration; harnesses are hard-coded to them by name.
    defaults [:read]
  end

  attributes do
    uuid_primary_key :id, public?: true
    attribute :name, :string, public?: true, allow_nil?: false
  end

  relationships do
    has_many :models, Minions.Workflow.Model, destination_attribute: :vendor_id, public?: true
  end

  identities do
    identity :unique_name, [:name]
  end
end
