defmodule Minions.Workflow.PlanEntry do
  @moduledoc "One ticket in a plan, with the tickets in the same plan it waits for."

  use Ash.Resource, data_layer: :embedded, extensions: [AshTypescript.Resource]

  typescript do
    type_name "PlanEntry"
  end

  attributes do
    attribute :ticket_id, :uuid, public?: true, allow_nil?: false

    attribute :depends_on, {:array, :uuid},
      public?: true,
      allow_nil?: false,
      default: [],
      constraints: [max_length: 100]
  end
end
