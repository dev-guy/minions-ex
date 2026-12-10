defmodule Minions.Workflow.Plan.ValidEntries do
  @moduledoc """
  Each ticket appears once, is tracked and not archived (unless the plan
  already had it), and its prerequisites are in the same plan without a loop.
  """

  use Ash.Resource.Validation

  require Ash.Query

  alias Minions.Workflow.Ticket

  @impl true
  def validate(changeset, _opts, context) do
    entries = Ash.Changeset.get_attribute(changeset, :entries) || []
    graph = Map.new(entries, &{&1.ticket_id, &1.depends_on})

    cond do
      map_size(graph) != length(entries) ->
        error("A ticket can only appear once per plan.")

      Enum.any?(graph, fn {_, deps} -> Enum.any?(deps, &(not Map.has_key?(graph, &1))) end) ->
        error("Prerequisites must be selected in this plan.")

      Enum.any?(Map.keys(graph), &reaches_itself?(&1, graph)) ->
        error("A ticket cannot depend on itself, directly or indirectly.")

      not available?(Map.keys(graph), changeset.data.entries, context) ->
        error("A selected ticket is no longer available.")

      true ->
        :ok
    end
  end

  defp error(message), do: {:error, field: :entries, message: message}

  defp reaches_itself?(start, graph),
    do: reaches?(Map.fetch!(graph, start), start, graph, MapSet.new())

  defp reaches?([], _target, _graph, _seen), do: false
  defp reaches?([target | _], target, _graph, _seen), do: true

  defp reaches?([id | rest], target, graph, seen) do
    if MapSet.member?(seen, id),
      do: reaches?(rest, target, graph, seen),
      else: reaches?(Map.fetch!(graph, id) ++ rest, target, graph, MapSet.put(seen, id))
  end

  # A ticket already in the plan may stay after it's archived or deleted.
  defp available?(ids, previous, context) do
    kept = MapSet.new(previous || [], & &1.ticket_id)

    case Enum.reject(ids, &MapSet.member?(kept, &1)) do
      [] ->
        true

      added ->
        live =
          Ticket
          |> Ash.Query.filter(id in ^added and archived == false)
          |> Ash.Query.select([:id])
          |> Ash.read!(Ash.Context.to_opts(context))

        length(live) == length(added)
    end
  end
end
