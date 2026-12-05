defmodule Minions.Workflow.ReviewRecheckTest do
  use Minions.DataCase, async: false

  alias Minions.Integrations.ReviewCheckWorker

  alias Minions.Workflow.{
    PullRequest,
    Repository,
    Reservation,
    ReviewRecheck,
    Ticket,
    WorkingDirectory,
    WorkItem
  }

  alias Minions.Workflow.{ReviewCheck, Store}

  @url "https://github.com/example/app/pull/7"
  @checked ~U[2026-11-27 10:00:00.000000Z]
  @now ~U[2026-11-27 11:30:00.000000Z]

  setup do
    ticket =
      Store.create(Ticket, %{linear_id: Ash.UUID.generate(), identifier: "PROJ-1", title: "T"})

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id})

    pr =
      Store.create(PullRequest, %{
        work_item_id: item.id,
        number: 7,
        url: @url,
        state: "OPEN",
        head: "PROJ-1",
        head_sha: "abc"
      })

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/review-recheck",
        kind: "clone",
        repository_id: repo.id,
        branch: "PROJ-1",
        pr_number: 7,
        pr_url: @url
      })

    reservation = Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    checked()
    %{item: item, pr: pr, reservation: reservation}
  end

  # The PR's report, as left by a check at `at` (nil: never checked).
  defp checked(at \\ @checked) do
    Store.update(ReviewCheck.report!(@url), %{review_checked_at: at, review_check_head_sha: "abc"})
  end

  defp report, do: ReviewCheck.report(@url)

  defp queued, do: Repo.all(Oban.Job) |> Enum.filter(&(&1.worker == inspect(ReviewCheckWorker)))

  test "an hour-old check with no new activity is left alone" do
    assert :ok = ReviewRecheck.enqueue_stale(@now)
    assert queued() == []
  end

  test "new commits trigger a recheck once the last check is an hour old", %{item: item, pr: pr} do
    Store.update(pr, %{head_sha: "def"})
    checked(~U[2026-11-27 11:00:00.000000Z])
    assert :ok = ReviewRecheck.enqueue_stale(@now)
    assert queued() == []

    checked()
    assert :ok = ReviewRecheck.enqueue_stale(@now)
    assert [job] = queued()
    assert job.args["subject_id"] == item.id
  end

  test "reviews and comments after the check are signals, pending reviews are not", %{pr: pr} do
    assert ReviewRecheck.signals(report(), pr) == []

    pr =
      Store.update(pr, %{
        reviews: [
          %{"state" => "APPROVED", "submittedAt" => "2026-11-27T09:00:00Z"},
          %{"state" => "PENDING", "submittedAt" => "2026-11-27T10:30:00Z"}
        ]
      })

    assert ReviewRecheck.signals(report(), pr) == []

    pr =
      Store.update(pr, %{
        reviews: [%{"state" => "CHANGES_REQUESTED", "submittedAt" => "2026-11-27T10:30:00Z"}],
        last_comment_at: ~U[2026-11-27 10:45:00.000000Z]
      })

    assert ReviewRecheck.signals(report(), pr) == [:new_review, :new_comment]
  end

  test "unreserved work items are never checked", %{reservation: reservation} do
    checked(nil)
    Store.update(reservation, %{released_at: @now})
    assert :ok = ReviewRecheck.enqueue_stale(@now)
    assert queued() == []
  end

  test "never-checked and closed PRs", %{pr: pr} do
    checked(nil)
    Store.update(pr, %{state: "MERGED"})
    assert :ok = ReviewRecheck.enqueue_stale(@now)
    assert queued() == []

    Store.update(pr, %{state: "OPEN"})
    assert :ok = ReviewRecheck.enqueue_stale(@now)
    assert [_] = queued()

    # A check already waiting in the queue is not enqueued again.
    Store.update(report(), %{review_check_status: nil})
    assert :ok = ReviewRecheck.enqueue_stale(@now)
    assert [_] = queued()
  end
end
