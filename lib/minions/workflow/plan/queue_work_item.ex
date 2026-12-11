defmodule Minions.Workflow.Plan.QueueWorkItem do
  @moduledoc "A work item on a queued ticket, as `Minions.Workflow.Plan.Queue` reports it."

  use Ash.Resource, data_layer: :embedded, extensions: [AshTypescript.Resource]

  typescript do
    type_name "PlanQueueWorkItem"
  end

  attributes do
    attribute :id, :uuid, public?: true, allow_nil?: false, primary_key?: true
    attribute :repository, :string, public?: true, allow_nil?: false
    attribute :branch, :string, public?: true
    attribute :status, :string, public?: true, allow_nil?: false
    attribute :next_step, :string, public?: true
    # The checkout reserved for this work item, if any.
    attribute :checkout_id, :uuid, public?: true
  end
end
