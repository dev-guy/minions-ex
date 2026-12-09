defmodule Minions.Integrations.RefreshScheduler do
  use Oban.Worker, queue: :sync, max_attempts: 3, unique: [period: 60]

  import Ecto.Query
  alias Minions.Integrations.SyncWorker
  alias Minions.Workflow.RefreshSettings

  @impl true
  def perform(_job) do
    if Minions.Activity.recent?(), do: enqueue_due(), else: :ok
  end

  def enqueue_due(now \\ DateTime.utc_now()) do
    settings = RefreshSettings.current()

    [
      github: settings.github_minutes,
      directories: settings.directory_scan_minutes,
      harness_usage: settings.harness_usage_minutes,
      # TicketRefresh checks each snapshot against the saved interval. Check
      # every minute so recently tracked tickets do not wait an extra interval.
      tracked_tickets: 1
    ]
    |> Enum.reduce_while(:ok, fn {kind, minutes}, :ok ->
      kind = to_string(kind)

      last_enqueued =
        from(job in Oban.Job,
          where: job.worker == ^Oban.Worker.to_string(SyncWorker),
          where: fragment("?->>'kind'", job.args) == ^kind,
          where: job.state not in ["cancelled", "discarded"],
          select: max(job.inserted_at)
        )
        |> Minions.Repo.one()

      if is_nil(last_enqueued) || DateTime.diff(now, last_enqueued) >= minutes * 60 do
        case %{kind: kind} |> SyncWorker.new() |> Oban.insert() do
          {:ok, _} -> {:cont, :ok}
          {:error, error} -> {:halt, {:error, error}}
        end
      else
        {:cont, :ok}
      end
    end)
  end
end
