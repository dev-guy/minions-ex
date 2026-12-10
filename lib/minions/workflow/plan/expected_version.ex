defmodule Minions.Workflow.Plan.ExpectedVersion do
  @moduledoc """
  Refuses a save made from an older copy of the plan. `optimistic_lock` then
  covers a save that lands between this check and the write.
  """

  use Ash.Resource.Validation

  alias Ash.Error.Changes.StaleRecord

  @impl true
  def validate(changeset, _opts, _context) do
    if Ash.Changeset.get_argument(changeset, :version) == changeset.data.version,
      do: :ok,
      else:
        {:error,
         StaleRecord.exception(
           resource: inspect(changeset.resource),
           filter: %{version: changeset.data.version}
         )}
  end
end
