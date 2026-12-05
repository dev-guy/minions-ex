defmodule Minions.Workflow.Event do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "workflow_events"
    repo Minions.Repo
  end

  typescript do
    type_name "Event"
  end

  actions do
    defaults [:read, :destroy, create: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :kind, :string, public?: true, allow_nil?: false
    attribute :previous_status, :string, public?: true, allow_nil?: true
    attribute :new_status, :string, public?: true, allow_nil?: true
    attribute :source, :string, public?: true, allow_nil?: false, default: "manual"
    attribute :actor, :string, public?: true, allow_nil?: false, default: "local_user"
    attribute :rationale, :string, public?: true, allow_nil?: true
    attribute :evidence, :map, public?: true, allow_nil?: false, default: %{}
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :work_item, Minions.Workflow.WorkItem, allow_nil?: false, public?: true
  end
end
