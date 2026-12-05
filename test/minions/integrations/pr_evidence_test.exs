defmodule Minions.Integrations.PrEvidenceTest do
  use ExUnit.Case, async: false
  alias Minions.Integrations.PrEvidence

  @url "https://github.com/example/app/pull/7"

  # Answers gh reads like GitHub would. `heads` is the PR head on each read of the PR.
  defp stub_gh(config \\ []) do
    heads = Keyword.get(config, :heads, ["abc", "abc"])
    commits = Keyword.get(config, :commits, [%{"sha" => "abc"}])
    commit_count = Keyword.get(config, :commit_count, 1)
    reads = start_supervised!({Agent, fn -> heads end})
    test_pid = self()

    Application.put_env(:minions, :pr_evidence_command, fn "gh", args, opts ->
      send(test_pid, {:gh, args, opts})

      case Enum.drop(args, 3) do
        ["user"] ->
          {Jason.encode!(%{login: "me", id: 1, name: "Me", email: "hidden"}), 0}

        ["repos/example/app/pulls/7"] ->
          head = Agent.get_and_update(reads, fn [h | rest] -> {h, rest} end)

          {Jason.encode!(%{
             number: 7,
             title: "Fix it",
             state: "open",
             body: "Body",
             html_url: @url,
             head: %{sha: head, ref: "TEAM-7"},
             user: %{login: "author"},
             commits: commit_count
           }), 0}

        ["repos/example/app/pulls/7/reviews?per_page=100" | _] ->
          {Jason.encode!([
             [%{id: 1, state: "COMMENTED", body: "Nit", user: %{login: "reviewer"}}]
           ]), 0}

        ["repos/example/app/pulls/7/commits?per_page=100" | _] ->
          pages =
            for commit <- commits do
              Map.merge(commit, %{
                "html_url" => "https://github.com/example/app/commit/#{commit["sha"]}",
                "author" => %{"login" => "author"},
                "committer" => nil,
                "commit" => %{"message" => "Fix", "author" => %{}, "committer" => %{}}
              })
            end

          {Jason.encode!([pages]), 0}

        [_paginated | _] ->
          {"[[]]", 0}
      end
    end)

    on_exit(fn -> Application.delete_env(:minions, :pr_evidence_command) end)
  end

  test "collects the PR, reviews, comments and commits as the gh identity" do
    stub_gh()
    evidence = PrEvidence.collect(@url, [{"GH_TOKEN", "token"}])

    assert evidence["complete"] == true
    assert {:ok, _, _} = DateTime.from_iso8601(evidence["collected_at"])
    assert evidence["viewer"] == %{"login" => "me", "id" => 1, "name" => "Me"}

    assert evidence["pr"] == %{
             "number" => 7,
             "title" => "Fix it",
             "state" => "open",
             "body" => "Body",
             "url" => @url,
             "repository" => "example/app",
             "head_sha" => "abc",
             "branch" => "TEAM-7",
             "author_login" => "author"
           }

    assert [%{"id" => 1, "login" => "reviewer", "state" => "COMMENTED"}] = evidence["reviews"]
    assert evidence["inline_comments"] == []
    assert evidence["discussion_comments"] == []

    assert [%{"sha" => "abc", "author_login" => "author", "committer_login" => nil}] =
             evidence["commits"]

    # Every read uses the identity's environment.
    assert_received {:gh, ["api", "--hostname", "github.com", "user"], opts}
    assert opts[:env] == [{"GH_TOKEN", "token"}]
  end

  test "refuses evidence when the PR head moves during collection" do
    stub_gh(heads: ["abc", "def"])

    assert_raise Minions.Workflow.Error, ~r/head changed/, fn ->
      PrEvidence.collect(@url)
    end
  end

  test "refuses evidence when GitHub returns fewer commits than the PR has" do
    stub_gh(commit_count: 250)

    assert_raise Minions.Workflow.Error, ~r/only part of the PR's commits/, fn ->
      PrEvidence.collect(@url)
    end
  end

  test "a failed gh read names the problem" do
    Application.put_env(:minions, :pr_evidence_command, fn _, _, _ -> {"HTTP 404", 1} end)
    on_exit(fn -> Application.delete_env(:minions, :pr_evidence_command) end)

    error = assert_raise Minions.Workflow.Error, fn -> PrEvidence.collect(@url) end
    assert error.code == "github_read_failed"
    assert error.output == "HTTP 404"
  end
end
