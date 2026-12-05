defmodule Minions.Workflow.ReviewRecheck do
  @moduledoc """
  Re-runs the agent review check for open PRs of work items reserved in a directory,
  when the last check is over an hour old and has since gone stale: new commits,
  a new review, or a new comment. A reserved PR that was never checked is checked.
  """
  import Ecto.Query
  import Minions.Workflow.Store
  alias Minions.Integrations.ReviewCheckWorker
  alias Minions.Workflow.{PullRequest, Reservation, ReviewCheck, WorkItem}

  @min_age_seconds 3600

  def enqueue_stale(now \\ now()) do
    queued = queued_urls()

    for reservation <- all(Reservation),
        is_nil(reservation.released_at),
        item = get(WorkItem, reservation.work_item_id),
        pr = find(PullRequest, work_item_id: item.id),
        pr && pr.state == "OPEN" && target_url(item) == pr.url,
        String.downcase(pr.url) not in queued,
        stale?(ReviewCheck.report(pr.url), pr, now) do
      ReviewCheck.enqueue(item.id)
    end

    :ok
  end

  # `report` is the PR's report, or nil if it was never checked.
  def stale?(nil, _pr, _now), do: true

  def stale?(report, pr, now) do
    cond do
      is_nil(report.review_checked_at) -> true
      DateTime.diff(now, report.review_checked_at) < @min_age_seconds -> false
      true -> signals(report, pr) != []
    end
  end

  def signals(report, pr) do
    since = report.review_checked_at

    [
      pr.head_sha != report.review_check_head_sha && :new_commits,
      Enum.any?(pr.reviews, &(&1["state"] != "PENDING" && after?(&1["submittedAt"], since))) &&
        :new_review,
      pr.last_comment_at && DateTime.after?(pr.last_comment_at, since) && :new_comment
    ]
    |> Enum.filter(& &1)
  end

  # Only judge the PR whose state we have synced; the check itself targets this URL.
  defp target_url(item) do
    ReviewCheck.target(item).url
  rescue
    _error in Minions.Workflow.Error -> nil
  end

  defp after?(timestamp, since) when is_binary(timestamp) do
    case DateTime.from_iso8601(timestamp) do
      {:ok, at, _} -> DateTime.after?(at, since)
      _ -> false
    end
  end

  defp after?(_, _), do: false

  defp queued_urls do
    from(job in Oban.Job,
      where: job.worker == ^Oban.Worker.to_string(ReviewCheckWorker),
      where: job.state in ["available", "scheduled", "executing", "retryable"],
      select: fragment("lower(?->>'pr_url')", job.args)
    )
    |> Minions.Repo.all()
  end
end
