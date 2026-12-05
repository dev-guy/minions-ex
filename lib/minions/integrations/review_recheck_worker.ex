defmodule Minions.Integrations.ReviewRecheckWorker do
  use Oban.Worker, queue: :sync, max_attempts: 1, unique: [period: 600]

  @impl true
  def perform(_job) do
    if Minions.Activity.recent?(), do: Minions.Workflow.ReviewRecheck.enqueue_stale(), else: :ok
  end
end
