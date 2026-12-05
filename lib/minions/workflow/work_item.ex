defmodule Minions.Workflow.WorkItem do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "work_items"
    repo Minions.Repo
  end

  typescript do
    type_name "WorkItem"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :status, :string, public?: true, allow_nil?: false, default: "new"

    attribute :priority, :integer,
      public?: true,
      allow_nil?: false,
      default: 0,
      constraints: [min: 0, max: 4]

    attribute :owner, :string, public?: true, allow_nil?: false, default: "You"
    attribute :branch, :string, public?: true, allow_nil?: true
    # The gh account that acts for this work item, overriding its repository's.
    attribute :github_login, :string, public?: true, allow_nil?: true
    attribute :qa_resume_status, :string, public?: true
    attribute :testing, :string, public?: true, allow_nil?: false, default: "not_run"
    attribute :preparation, :string, public?: true, allow_nil?: true
    attribute :preparation_error, :string, public?: true, allow_nil?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    has_one :active_reservation, Minions.Workflow.Reservation do
      destination_attribute :work_item_id
      filter expr(is_nil(released_at))
    end

    # The original ticket remains the primary ticket and branch-naming source.
    belongs_to :ticket, Minions.Workflow.Ticket, allow_nil?: false, public?: true
    belongs_to :repository, Minions.Workflow.Repository, allow_nil?: false, public?: true

    many_to_many :additional_tickets, Minions.Workflow.Ticket do
      through Minions.Workflow.WorkItemTicket
      source_attribute_on_join_resource :work_item_id
      destination_attribute_on_join_resource :ticket_id
      public? true
      sort team_key: :asc, ticket_number: :asc
    end
  end

  calculations do
    # The status's position in the workflow, so sorting follows workflow order.
    calculate :status_rank,
              :integer,
              expr(
                fragment(
                  "array_position(?::text[], ?)",
                  ^Minions.Workflow.Actions.statuses(),
                  status
                )
              )
  end
end
