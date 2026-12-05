defmodule Minions.Integrations.DirectoryPullRequestWorker do
  @moduledoc "Looks up the PR for a directory's current branch after the branch changes."
  use Oban.Worker,
    queue: :github_sync,
    max_attempts: 3,
    # One pending lookup per directory; a running one may be for an older branch,
    # so a new change can still queue another.
    unique: [
      period: :infinity,
      keys: [:directory_id],
      states: [:available, :scheduled, :retryable]
    ]

  import Minions.Workflow.Store
  alias Minions.Workflow.WorkingDirectory

  @impl true
  def perform(%Oban.Job{args: %{"directory_id" => id}}) do
    case find(WorkingDirectory, id: id) do
      %{available: true, removed_at: nil} = directory ->
        # A failed lookup is recorded on the directory as its PR error, then retried.
        case Minions.Integrations.GitHub.sync_directories([directory]) do
          0 -> :ok
          _ -> {:error, "GitHub PR lookup failed for #{directory.path}"}
        end

      _ ->
        :ok
    end
  end
end
