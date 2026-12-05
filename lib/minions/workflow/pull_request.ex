defmodule Minions.Workflow.PullRequest do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "pull_requests"
    repo Minions.Repo
  end

  typescript do
    type_name "PullRequest"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :number, :integer, public?: true, allow_nil?: false
    attribute :url, :string, public?: true, allow_nil?: false
    attribute :title, :string, public?: true
    attribute :state, :string, public?: true, allow_nil?: false
    attribute :draft, :boolean, public?: true
    attribute :head, :string, public?: true, allow_nil?: false
    attribute :head_sha, :string, public?: true, allow_nil?: false
    attribute :review_decision, :string, public?: true, allow_nil?: true
    attribute :reviews, {:array, :map}, public?: true, allow_nil?: false, default: []
    attribute :last_comment_at, :utc_datetime_usec, public?: true, allow_nil?: true
    attribute :merged_at, :utc_datetime_usec, public?: true, allow_nil?: true
    attribute :synced_at, :utc_datetime_usec, public?: true, allow_nil?: true
    attribute :error, :string, public?: true, allow_nil?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :work_item, Minions.Workflow.WorkItem, allow_nil?: false, public?: true
  end

  identities do
    identity :work_item, [:work_item_id]
  end
end
