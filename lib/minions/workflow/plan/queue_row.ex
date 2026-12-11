defmodule Minions.Workflow.Plan.QueueRow do
  @moduledoc "One entry of `Minions.Workflow.Plan.Queue`: its ticket, readiness and work items."

  use Ash.Resource, data_layer: :embedded, extensions: [AshTypescript.Resource]

  typescript do
    type_name "PlanQueueRow"
  end

  attributes do
    attribute :ticket_id, :uuid, public?: true, allow_nil?: false
    # Nil once the ticket is no longer tracked.
    attribute :identifier, :string, public?: true
    attribute :title, :string, public?: true
    attribute :url, :string, public?: true
    attribute :depends_on, {:array, :uuid}, public?: true, allow_nil?: false, default: []

    attribute :state, :atom,
      public?: true,
      allow_nil?: false,
      constraints: [one_of: [:ready, :waiting, :done]]

    attribute :reason, :string, public?: true, allow_nil?: false

    attribute :work_items, {:array, Minions.Workflow.Plan.QueueWorkItem},
      public?: true,
      allow_nil?: false,
      default: []
  end
end
