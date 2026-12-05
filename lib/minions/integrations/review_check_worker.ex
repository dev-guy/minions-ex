defmodule Minions.Integrations.ReviewCheckWorker do
  use Oban.Worker, queue: :review_checks, max_attempts: 1

  @impl true
  def perform(%Oban.Job{args: args}), do: Minions.Workflow.ReviewCheck.perform(args)
end
