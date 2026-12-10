defmodule Minions.Workflow.Plan.Unplanned do
  @moduledoc "Unarchived tickets in the plan's Linear cycle that the plan leaves out."

  use Ash.Resource.Calculation

  require Ash.Query

  alias Minions.Workflow.Plan.TicketSummary
  alias Minions.Workflow.Ticket

  @impl true
  def load(_query, _opts, _context), do: [:cycle, :entries]

  @impl true
  def calculate(plans, _opts, context), do: Enum.map(plans, &unplanned(&1, context))

  defp unplanned(%{cycle: nil}, _context), do: []

  defp unplanned(plan, context) do
    planned = Enum.map(plan.entries, & &1.ticket_id)

    Ticket
    |> Ash.Query.filter(cycle == ^plan.cycle and archived == false and id not in ^planned)
    |> Ash.Query.sort(team_key: :asc, ticket_number: :asc, id: :asc)
    |> Ash.Query.select([:id, :identifier, :title, :url])
    |> Ash.read!(Ash.Context.to_opts(context))
    |> Enum.map(
      &%TicketSummary{id: &1.id, identifier: &1.identifier, title: &1.title, url: &1.url}
    )
  end
end
