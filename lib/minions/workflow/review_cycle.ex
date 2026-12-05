defmodule Minions.Workflow.ReviewCycle do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "review_cycles"
    repo Minions.Repo
  end

  typescript do
    type_name "ReviewCycle"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :sequence, :integer, public?: true, allow_nil?: false
    attribute :head_sha, :string, public?: true, allow_nil?: true

    attribute :expected_reviewers, {:array, :string},
      public?: true,
      allow_nil?: false,
      default: []

    attribute :manual_reviews, :map, public?: true, allow_nil?: false, default: %{}
    attribute :completed_at, :utc_datetime_usec, public?: true, allow_nil?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :work_item, Minions.Workflow.WorkItem, allow_nil?: false, public?: true
  end

  identities do
    identity :round, [:work_item_id, :sequence]
  end
end
