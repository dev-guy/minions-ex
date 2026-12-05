defmodule Minions.Workflow.Store do
  require Ash.Query
  alias Minions.Workflow.Error

  def all(resource), do: Ash.read!(resource)

  def find(resource, filters) do
    filters =
      Enum.map(filters, fn
        {key, nil} -> {key, [is_nil: true]}
        pair -> pair
      end)

    resource |> Ash.Query.filter(^filters) |> Ash.read_one!()
  end

  def get(resource, id),
    do: Ash.get!(resource, id) || fail("not_found", "This record no longer exists.")

  def create(resource, attrs), do: Ash.create!(resource, attrs)
  def update(record, attrs), do: Ash.update!(record, attrs)

  def upsert(resource, filters, attrs) do
    case find(resource, filters) do
      nil -> create(resource, attrs)
      record -> update(record, attrs)
    end
  end

  def now, do: DateTime.utc_now()
  def fail(code, detail), do: raise(Error, code: code, detail: detail)

  def transaction(fun) do
    Ash.transact(
      Minions.Workflow.WorkItem,
      fn ->
        # Serialize local workflow writes across requests and background jobs.
        Minions.Repo.query!("SELECT pg_advisory_xact_lock(703016)")
        fun.()
      end,
      timeout: 180_000
    )
  end
end
