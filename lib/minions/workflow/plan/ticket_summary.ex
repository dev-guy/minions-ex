defmodule Minions.Workflow.Plan.TicketSummary do
  @moduledoc "A ticket's ID and title, as `Minions.Workflow.Plan.Unplanned` lists them."

  use Ash.Resource, data_layer: :embedded, extensions: [AshTypescript.Resource]

  typescript do
    type_name "PlanTicketSummary"
  end

  attributes do
    attribute :id, :uuid, public?: true, allow_nil?: false, primary_key?: true
    attribute :identifier, :string, public?: true, allow_nil?: false
    attribute :title, :string, public?: true, allow_nil?: false
    attribute :url, :string, public?: true
  end
end
