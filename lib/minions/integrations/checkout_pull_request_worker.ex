defmodule Minions.Integrations.CheckoutPullRequestWorker do
  @moduledoc "Looks up the PR for a checkout's current branch after the branch changes."
  use Oban.Worker,
    queue: :github_sync,
    max_attempts: 3,
    # One pending lookup per checkout; a running one may be for an older branch,
    # so a new change can still queue another.
    unique: [
      period: :infinity,
      keys: [:checkout_id],
      states: [:available, :scheduled, :retryable]
    ]

  import Minions.Workflow.Store
  alias Minions.Workflow.Checkout

  @impl true
  def perform(%Oban.Job{args: %{"checkout_id" => id}}) do
    case find(Checkout, id: id) do
      %{available: true, removed_at: nil} = checkout ->
        # A failed lookup is recorded on the checkout as its PR error, then retried.
        case Minions.Integrations.GitHub.sync_checkouts([checkout]) do
          0 -> :ok
          _ -> {:error, "GitHub PR lookup failed for #{checkout.path}"}
        end

      _ ->
        :ok
    end
  end
end
