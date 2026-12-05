defmodule Minions.PullRequestTitlesTest do
  use Minions.DataCase, async: false
  alias Minions.Workflow.{Commands, PullRequest, Repository, Store, Ticket, WorkItem}

  setup do
    on_exit(fn -> Application.delete_env(:minions, :github_command) end)

    ticket =
      Store.create(Ticket, %{linear_id: Ash.UUID.generate(), identifier: "PRT-1", title: "T"})

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item =
      Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id, branch: "PRT-1"})

    Store.create(PullRequest, %{
      work_item_id: item.id,
      number: 1,
      url: "https://github.com/example/app/pull/1",
      title: "Saved title",
      state: "OPEN",
      head: "PRT-1",
      head_sha: "abc"
    })

    %{user: Ash.Seed.seed!(Minions.Accounts.User, %{email: "pr-titles@example.test"})}
  end

  defp titles(user, urls) do
    Commands
    |> Ash.ActionInput.for_action(:pull_request_titles, %{urls: urls}, actor: user)
    |> Ash.run_action()
  end

  test "uses saved PRs and asks GitHub only for the rest, one query per repository", %{user: user} do
    test = self()

    Application.put_env(:minions, :github_command, fn "gh", ["api", "graphql" | args], _opts ->
      send(test, {:gh, args})
      query = Enum.at(args, 1)

      if Enum.member?(args, "owner=example") do
        assert query =~ "p0: pullRequest(number: 2)"
        assert query =~ "p1: pullRequest(number: 3)"
        # A missing PR fails the exit status but the found one still prints.
        {Jason.encode!(%{data: %{repository: %{p0: %{title: "Remote title"}, p1: nil}}}), 1}
      else
        {Jason.encode!(%{data: %{repository: %{p0: %{title: "Other repo"}}}}), 0}
      end
    end)

    assert {:ok, %{titles: found}} =
             titles(user, [
               "https://github.com/example/app/pull/1",
               "https://github.com/example/app/pull/2",
               "https://github.com/example/app/pull/3",
               "https://github.com/other/lib/pull/7"
             ])

    assert found == %{
             "https://github.com/example/app/pull/1" => "Saved title",
             "https://github.com/example/app/pull/2" => "Remote title",
             "https://github.com/other/lib/pull/7" => "Other repo"
           }

    assert_received {:gh, _}
    assert_received {:gh, _}
    refute_received {:gh, _}
  end

  test "returns saved titles when GitHub fails", %{user: user} do
    Application.put_env(:minions, :github_command, fn _, _, _ -> {"gh: not logged in", 4} end)

    assert {:ok, %{titles: titles}} =
             titles(user, [
               "https://github.com/example/app/pull/1",
               "https://github.com/example/app/pull/9"
             ])

    assert titles == %{"https://github.com/example/app/pull/1" => "Saved title"}
  end

  test "rejects URLs that aren't GitHub PRs", %{user: user} do
    assert {:error, _} = titles(user, ["https://example.com/a/b/pull/1"])
  end
end
