defmodule Minions.Workflow.Plan.UniqueCycles do
  @moduledoc "Drops repeated cycles, keeping the first."

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.fetch_change(changeset, :cycles) do
      {:ok, cycles} when is_list(cycles) ->
        Ash.Changeset.force_change_attribute(changeset, :cycles, Enum.uniq(cycles))

      _ ->
        changeset
    end
  end
end
