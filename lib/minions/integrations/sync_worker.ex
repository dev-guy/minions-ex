defmodule Minions.Integrations.SyncWorker do
  use Oban.Worker,
    queue: :github_sync,
    max_attempts: 5,
    unique: [
      # One pending run per kind, so slow syncs cannot pile up a backlog.
      period: :infinity,
      keys: [:kind, :user_id],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  @impl Oban.Worker
  def new(args, opts) do
    queue =
      case Map.get(args, :kind) || Map.get(args, "kind") do
        "directories" -> :directory_scans
        "tracked_tickets" -> :ticket_sync
        "harness_usage" -> :harness_usage
        _ -> :github_sync
      end

    super(args, Keyword.put(opts, :queue, queue))
  end

  @impl true
  # Older queued Linear jobs must never fetch or import tickets.
  def perform(%Oban.Job{args: %{"kind" => "linear"}}), do: :ok

  # Old jobs may still be retried in :sync. Forward them without doing slow work
  # in the shared queue; job insertion retains the normal uniqueness rules.
  def perform(%Oban.Job{queue: "sync", args: %{"kind" => kind} = args})
      when kind in ["github", "directories"] do
    case args |> new() |> Oban.insert() do
      {:ok, _job} -> :ok
      {:error, changeset} -> {:error, changeset}
    end
  end

  def perform(%Oban.Job{args: %{"kind" => kind}}) do
    case kind do
      "tracked_tickets" -> Minions.Integrations.TicketRefresh.sync()
      "github" -> Minions.Workflow.Actions.run(:sync_github, %{})
      "directories" -> Minions.Workflow.Actions.run(:rescan, %{})
      "harness_usage" -> Minions.Agents.HarnessUsage.refresh_all()
    end
    |> finish()
  end

  defp finish({:ok, _}), do: :ok
  defp finish({:error, error}), do: {:error, Exception.message(error)}
end
