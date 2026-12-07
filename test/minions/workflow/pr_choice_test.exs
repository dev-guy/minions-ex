defmodule Minions.Integrations.PrChoiceTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.GitHub

  alias Minions.Workflow.{
    Actions,
    PullRequest,
    Repository,
    Reservation,
    Store,
    Ticket,
    WorkingDirectory,
    WorkItem
  }

  setup do
    ticket =
      Store.create(Ticket, %{linear_id: Ash.UUID.generate(), identifier: "PROJ-1", title: "PR"})

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git",
        default_branch: "main"
      })

    item =
      Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id, branch: "PROJ-1"})

    saved =
      for key <- [:github_command, :pr_health_command, :directory_pr_lookup],
          do: {key, Application.fetch_env(:minions, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, value} -> Application.put_env(:minions, key, value)
          :error -> Application.delete_env(:minions, key)
        end
      end
    end)

    Application.put_env(:minions, :pr_health_command, fn _, _, _ -> {"", 1} end)
    Application.put_env(:minions, :directory_pr_lookup, fn _, _ -> [] end)
    %{item: item, repo: repo}
  end

  defp branch_prs(prs) do
    Application.put_env(:minions, :github_command, fn
      "gh", ["auth" | _], _ ->
        {"", 0}

      "gh", ["pr", "list" | _], _ ->
        {Jason.encode!(Enum.map(prs, &Map.put(&1, "updatedAt", "2026-11-01T00:00:00Z"))), 0}

      "gh", ["pr", "view", number | _], _ ->
        pr = Enum.find(prs, &(to_string(&1["number"]) == number))

        {Jason.encode!(
           Map.merge(pr, %{
             "url" => "https://github.com/example/app/pull/#{number}",
             "headRefName" => "PROJ-1",
             "headRefOid" => "sha#{number}"
           })
         ), 0}
    end)
  end

  defp linked(item), do: Store.find(PullRequest, work_item_id: item.id)

  test "choose picks only an unambiguous PR, or the pinned one" do
    open = %{"number" => 3, "state" => "OPEN"}
    merged = %{"number" => 1, "state" => "MERGED"}
    closed = %{"number" => 2, "state" => "CLOSED"}

    assert GitHub.choose([merged, closed, open]) == {:ok, open}
    assert GitHub.choose([merged]) == {:ok, merged}
    assert GitHub.choose([merged, closed]) == :ambiguous
    assert GitHub.choose([open, %{"number" => 4, "state" => "OPEN"}]) == :ambiguous
    assert GitHub.choose([]) == :none
    assert GitHub.choose([merged, closed], 2) == {:ok, closed}
    assert GitHub.choose([merged, closed], 9) == :ambiguous
  end

  test "sync links no PR when several finished PRs share the branch", %{item: item} do
    branch_prs([%{"number" => 1, "state" => "MERGED"}, %{"number" => 2, "state" => "CLOSED"}])
    assert %{failed: 0} = GitHub.sync()
    assert linked(item) == nil

    branch_prs([%{"number" => 1, "state" => "MERGED"}, %{"number" => 3, "state" => "OPEN"}])
    GitHub.sync()
    assert linked(item).number == 3
  end

  test "a new open PR replaces a finished one only while the work item is in a directory",
       %{item: item, repo: repo} do
    branch_prs([%{"number" => 1, "state" => "MERGED"}])
    GitHub.sync()
    assert linked(item).number == 1

    branch_prs([%{"number" => 1, "state" => "MERGED"}, %{"number" => 5, "state" => "OPEN"}])
    GitHub.sync()
    assert linked(item).number == 1

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/pr-choice",
        kind: "clone",
        repository_id: repo.id,
        branch: "PROJ-1"
      })

    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    GitHub.sync()
    assert linked(item).number == 5
  end

  test "a directory on its work item's branch shows the work item's chosen PR",
       %{item: item, repo: repo} do
    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/pr-choice-dir",
        kind: "clone",
        repository_id: repo.id,
        branch: "PROJ-1"
      })

    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    prs = [%{"number" => 1, "state" => "MERGED"}, %{"number" => 2, "state" => "CLOSED"}]
    branch_prs(prs)

    Application.put_env(:minions, :directory_pr_lookup, fn _, "PROJ-1" ->
      Enum.map(prs, &Map.put(&1, "url", "https://github.com/example/app/pull/#{&1["number"]}"))
    end)

    GitHub.sync()
    assert Store.get(WorkingDirectory, directory.id).pr_error =~ "Several PRs"

    assert {:ok, %{pull_requests: listed}} =
             Actions.run(:branch_pull_requests, %{work_item_id: item.id})

    assert Enum.map(listed, & &1["number"]) == [1, 2]

    assert {:ok, _} = Actions.run(:link_pull_request, %{work_item_id: item.id, number: 2})
    assert linked(item).number == 2
    assert Store.get(WorkingDirectory, directory.id).pr_number == 2
  end

  test "a directory's choice must be one of its branch's PRs", %{repo: repo} do
    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/pr-choice-free",
        kind: "clone",
        repository_id: repo.id,
        branch: "PROJ-1"
      })

    branch_prs([%{"number" => 1, "state" => "MERGED"}, %{"number" => 2, "state" => "CLOSED"}])

    Application.put_env(:minions, :directory_pr_lookup, fn _, "PROJ-1" ->
      [%{"number" => 1, "state" => "MERGED"}, %{"number" => 2, "state" => "CLOSED"}]
    end)

    assert {:error, %{code: "invalid_pr"}} =
             Actions.run(:choose_directory_pull_request, %{directory_id: directory.id, number: 7})

    assert {:ok, _} =
             Actions.run(:choose_directory_pull_request, %{directory_id: directory.id, number: 2})

    updated = Store.get(WorkingDirectory, directory.id)
    assert updated.pr_choice == 2
    assert updated.pr_number == 2
  end

  # PRs keyed by number, each on its own head branch.
  defp prs_by_head(prs) do
    Application.put_env(:minions, :github_command, fn
      "gh", ["auth" | _], _ ->
        {"", 0}

      "gh", ["pr", "list", "--repo", _, "--head", head | _], _ ->
        {Jason.encode!(
           for(
             pr <- prs,
             pr["head"] == head,
             do: Map.put(pr, "updatedAt", "2026-11-01T00:00:00Z")
           )
         ), 0}

      "gh", ["pr", "view", number | _], _ ->
        pr = Enum.find(prs, &(to_string(&1["number"]) == number))

        {Jason.encode!(%{
           "number" => pr["number"],
           "state" => pr["state"],
           "url" => "https://github.com/example/app/pull/#{number}",
           "headRefName" => pr["head"],
           "headRefOid" => "sha#{number}"
         }), 0}
    end)

    Application.put_env(:minions, :directory_pr_lookup, fn _, head ->
      for pr <- prs,
          pr["head"] == head,
          do: Map.put(pr, "url", "https://github.com/example/app/pull/#{pr["number"]}")
    end)
  end

  defp reserved_checkout(item, repo, branch) do
    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/pr-choice-#{branch}",
        kind: "clone",
        repository_id: repo.id,
        branch: branch
      })

    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    directory
  end

  test "a stacked PR's work item follows its checkout off the base branch to its own",
       %{item: item, repo: repo} do
    # Reserved while the checkout was still on the stack's base branch.
    item = Store.update(item, %{branch: "PROJ-0"})

    prs_by_head([
      %{"number" => 1, "state" => "OPEN", "head" => "PROJ-0"},
      %{"number" => 2, "state" => "OPEN", "head" => "PROJ-1"}
    ])

    GitHub.sync()
    assert linked(item).number == 1

    reserved_checkout(item, repo, "PROJ-1")
    GitHub.sync()

    assert Store.get(WorkItem, item.id).branch == "PROJ-1"
    assert %{number: 2, head: "PROJ-1"} = linked(item)
  end

  test "an open PR keeps its work item when the checkout visits another branch",
       %{item: item, repo: repo} do
    prs_by_head([
      %{"number" => 1, "state" => "OPEN", "head" => "PROJ-1"},
      %{"number" => 2, "state" => "OPEN", "head" => "coworker"}
    ])

    GitHub.sync()
    reserved_checkout(item, repo, "coworker")
    GitHub.sync()

    assert Store.get(WorkItem, item.id).branch == "PROJ-1"
    assert linked(item).number == 1
  end

  test "starting a skill right after reserving follows the checkout to its own PR",
       %{item: item, repo: repo} do
    # An older work item for the ticket, last used on the stack's base branch.
    item = Store.update(item, %{branch: "PROJ-0"})

    prs_by_head([
      %{"number" => 1, "state" => "OPEN", "head" => "PROJ-0"},
      %{"number" => 2, "state" => "OPEN", "head" => "PROJ-1"}
    ])

    GitHub.sync()
    assert linked(item).number == 1

    # Reserved again on the ticket's branch, with no sync since.
    directory = reserved_checkout(item, repo, "PROJ-1")
    context = Minions.Agents.SkillContext.build(item, directory, %{branch: "PROJ-1"})

    assert context["pr.branch"] == "PROJ-1"
    assert context["pr.url"] == "https://github.com/example/app/pull/2"
  end
end
