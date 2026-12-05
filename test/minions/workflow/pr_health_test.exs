defmodule Minions.Integrations.PrHealthTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.{PrHealth, SyncWorker}
  alias Minions.Workflow.{PullRequest, Repository, Store, Ticket, WorkingDirectory, WorkItem}

  setup do
    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-900",
        title: "PR health"
      })

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item =
      Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id, branch: "PROJ-900"})

    pr = %{
      "number" => 42,
      "url" => "https://github.com/example/app/pull/42",
      "state" => "OPEN",
      "headRefName" => "PROJ-900",
      "headRefOid" => "abc"
    }

    Store.create(PullRequest, %{
      work_item_id: item.id,
      number: 42,
      url: pr["url"],
      state: "OPEN",
      head: "PROJ-900",
      head_sha: "abc"
    })

    Application.put_env(:minions, :github_command, fn "gh", args, _opts ->
      if hd(args) == "auth", do: {"", 0}, else: {Jason.encode!(pr), 0}
    end)

    Application.put_env(:minions, :pr_health_command, &gh_response/3)

    Application.put_env(:minions, :review_check_command, fn _, _, _ ->
      flunk("PR refresh must not run Codex")
    end)

    on_exit(fn ->
      for key <- [:github_command, :pr_health_command, :review_check_command],
          do: Application.delete_env(:minions, key)
    end)

    %{item: item, url: pr["url"]}
  end

  test "scheduled GitHub sync updates health without running a review and clears old failures" do
    assert :ok = SyncWorker.perform(%Oban.Job{args: %{"kind" => "github"}})
    updated = report()
    assert updated.review_check_has_merge_conflicts
    assert updated.review_check_checks_passed == false
    assert updated.review_check_failed_checks == ["CI", "Legacy"]
    assert updated.pr_health_head_sha == "abc"
    assert updated.pr_health_checked_at
    assert updated.review_check_status == nil
    assert updated.review_checked_at == nil

    Application.put_env(:minions, :pr_health_command, fn exe, args, opts ->
      {output, code} = gh_response(exe, args, opts)
      data = Jason.decode!(output)

      data =
        case Enum.at(args, 3) do
          "repos/example/app/pulls/42" ->
            Map.put(data, "mergeable", nil)

          endpoint ->
            if String.contains?(endpoint, "check-runs"),
              do: [
                %{
                  "check_runs" => [
                    %{"name" => "Pending", "status" => "in_progress", "conclusion" => nil}
                  ]
                }
              ],
              else: [%{"statuses" => []}]
        end

      {Jason.encode!(data), code}
    end)

    assert :ok = SyncWorker.perform(%Oban.Job{args: %{"kind" => "github"}})
    updated = report()
    assert updated.review_check_has_merge_conflicts == nil
    assert updated.review_check_checks_passed == true
    assert updated.review_check_failed_checks == []
  end

  test "scheduled sync reads current approvers from gh and clears revoked approvals", %{
    item: item,
    url: url
  } do
    previous_lookup = Application.fetch_env(:minions, :directory_pr_lookup)
    Application.delete_env(:minions, :directory_pr_lookup)

    on_exit(fn ->
      case previous_lookup do
        {:ok, lookup} -> Application.put_env(:minions, :directory_pr_lookup, lookup)
        :error -> Application.delete_env(:minions, :directory_pr_lookup)
      end
    end)

    directory =
      Store.create(WorkingDirectory, %{
        repository_id: item.repository_id,
        path: "/tmp/pr-approvals",
        kind: "clone",
        branch: "PROJ-900"
      })

    runner = Application.fetch_env!(:minions, :github_command)

    for state <- ["APPROVED", "DISMISSED"] do
      Application.put_env(:minions, :github_command, fn
        "gh", ["api", "graphql" | args], _opts ->
          assert Enum.any?(args, &String.contains?(&1, "latestOpinionatedReviews"))

          {Jason.encode!(%{
             data: %{
               repository: %{
                 pullRequests: %{
                   pageInfo: %{hasNextPage: false},
                   nodes: [
                     %{
                       number: 42,
                       url: url,
                       state: "OPEN",
                       reviewDecision:
                         if(state == "APPROVED", do: "APPROVED", else: "REVIEW_REQUIRED"),
                       approvalReviews: %{
                         pageInfo: %{hasNextPage: false},
                         nodes: [
                           %{
                             author: %{login: "alice"},
                             state: state,
                             submittedAt: "2026-11-11T20:00:00Z"
                           },
                           %{author: %{login: "commenter"}, state: "COMMENTED"}
                         ]
                       }
                     }
                   ]
                 }
               }
             }
           }), 0}

        exe, args, opts ->
          runner.(exe, args, opts)
      end)

      assert :ok = SyncWorker.perform(%Oban.Job{args: %{"kind" => "github"}})
      updated = Store.get(WorkingDirectory, directory.id)
      assert updated.pr_approval_synced_at
      assert updated.pr_error == nil

      assert updated.pr_approvals ==
               if(state == "APPROVED",
                 do: [%{"login" => "alice", "approved_at" => "2026-11-11T20:00:00Z"}],
                 else: []
               )

      assert report().review_checked_at == nil
    end
  end

  test "merged and closed PRs are not refreshed", %{item: item} do
    Application.put_env(:minions, :pr_health_command, fn _, _, _ ->
      flunk("finished PRs must not be fetched")
    end)

    pr = Store.find(PullRequest, work_item_id: item.id)

    for state <- ["MERGED", "CLOSED"] do
      Store.update(Store.find(PullRequest, id: pr.id), %{state: state})
      assert PrHealth.sync([item]) == 0
      assert report() == nil
    end
  end

  test "failed gh reads preserve the last snapshot", %{item: item} do
    PrHealth.refresh(item)
    previous = report()

    Application.put_env(:minions, :pr_health_command, fn _, _, _ ->
      {"authentication failed", 1}
    end)

    assert PrHealth.sync([item]) == 1
    assert report().pr_health_checked_at == previous.pr_health_checked_at
    assert report().review_check_failed_checks == ["CI", "Legacy"]
  end

  test "a head change during collection rejects the mixed snapshot", %{url: url} do
    counter = start_supervised!({Agent, fn -> 0 end})

    Application.put_env(:minions, :pr_health_command, fn exe, args, opts ->
      result = gh_response(exe, args, opts)

      if Enum.at(args, 3) == "repos/example/app/pulls/42" &&
           Agent.get_and_update(counter, &{&1, &1 + 1}) > 0 do
        {Jason.encode!(%{head: %{sha: "new", ref: "PROJ-900"}, mergeable: true}), 0}
      else
        result
      end
    end)

    assert_raise Minions.Workflow.Error, ~r/PR head changed/, fn -> PrHealth.fetch(url, []) end
  end

  defp report, do: Minions.Workflow.ReviewCheck.report("https://github.com/example/app/pull/42")

  test "a directory's open PR is refreshed without a work item or ticket" do
    repo = Store.find(Repository, name: "example/app")

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/pr-health-ticketless",
        kind: "clone",
        repository_id: repo.id,
        branch: "feature",
        pr_number: 77,
        pr_url: "https://github.com/example/app/pull/77",
        pr_state: "OPEN"
      })

    Application.put_env(:minions, :pr_health_command, fn "gh", args, opts ->
      if String.contains?(Enum.at(args, 3), "pulls/77") do
        {Jason.encode!(%{head: %{sha: "f77", ref: "feature"}, mergeable: true}), 0}
      else
        gh_response("gh", args, opts)
      end
    end)

    assert PrHealth.sync([], [directory]) == 0
    health = Minions.Workflow.ReviewCheck.report("https://github.com/example/app/pull/77")
    assert health.pr_health_head_sha == "f77"
    assert health.review_check_has_merge_conflicts == false
    assert health.review_check_failed_checks == ["CI", "Legacy"]
  end

  defp gh_response("gh", ["api", "--hostname", "github.com", endpoint | opts], _) do
    data =
      cond do
        String.contains?(endpoint, "check-runs") ->
          assert "--paginate" in opts && "--slurp" in opts

          [
            %{check_runs: [%{name: "CI", status: "completed", conclusion: "failure"}]},
            %{check_runs: [%{name: "CI", status: "completed", conclusion: "failure"}]}
          ]

        String.contains?(endpoint, "/status?") ->
          [%{statuses: [%{context: "Legacy", state: "error"}]}]

        true ->
          %{head: %{sha: "abc", ref: "PROJ-900"}, mergeable: false}
      end

    {Jason.encode!(data), 0}
  end
end
