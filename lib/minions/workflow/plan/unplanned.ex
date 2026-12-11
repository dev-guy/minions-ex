defmodule Minions.Workflow.Plan.Unplanned do
  @moduledoc "Unarchived tickets in the plan's Linear cycles that the plan leaves out."

  use Ash.Resource.Calculation

  require Ash.Query

  alias Minions.Workflow.Plan.TicketSummary
  alias Minions.Workflow.Ticket

  @impl true
  def load(_query, _opts, _context), do: [:cycles, :entries]

  @impl true
  def calculate(plans, _opts, context), do: Enum.map(plans, &unplanned(&1, context))

  defp unplanned(%{cycles: []}, _context), do: []

  defp unplanned(plan, context) do
    planned = Enum.map(plan.entries, & &1.ticket_id)
    cycles = Enum.map(plan.cycles, &parse/1)
    names = cycles |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    Ticket
    |> Ash.Query.filter(cycle in ^names and archived == false and id not in ^planned)
    |> Ash.Query.sort(team_key: :asc, ticket_number: :asc, id: :asc)
    |> Ash.Query.select([:id, :identifier, :title, :url, :team_key, :cycle])
    |> Ash.read!(Ash.Context.to_opts(context))
    |> Enum.filter(fn ticket ->
      Enum.any?(cycles, fn {team, name} ->
        name == ticket.cycle and team in [nil, ticket.team_key]
      end)
    end)
    |> Enum.map(
      &%TicketSummary{id: &1.id, identifier: &1.identifier, title: &1.title, url: &1.url}
    )
  end

  # "CORE · Cycle 42" is {"CORE", "Cycle 42"}; "Cycle 42" is {nil, "Cycle 42"}.
  defp parse(cycle) do
    case String.split(cycle, " · ", parts: 2) do
      [team, name] -> {team, name}
      [name] -> {nil, name}
    end
  end
end
