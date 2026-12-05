defmodule Minions.Workflow.WorkItemTicket do
  @moduledoc "Additional tickets sharing a work item's branch, PR, and workflow."
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "work_item_tickets"
    repo Minions.Repo
  end

  actions do
    defaults [:read, :destroy, create: [:work_item_id, :ticket_id]]
  end

  attributes do
    uuid_primary_key :id
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :work_item, Minions.Workflow.WorkItem, allow_nil?: false
    belongs_to :ticket, Minions.Workflow.Ticket, allow_nil?: false
  end

  identities do
    identity :work_item_ticket, [:work_item_id, :ticket_id]
  end
end
