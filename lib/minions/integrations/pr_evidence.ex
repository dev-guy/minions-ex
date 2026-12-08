defmodule Minions.Integrations.PrEvidence do
  @moduledoc """
  Collects a complete, read-only snapshot of a pull request's review history through
  gh, for the PR health check's agent to account for: the PR, its reviews, inline and
  discussion comments, and commits, as the signed-in gh identity sees them.

  Collection fails rather than returning partial evidence: if the PR's head moves
  while reading, or GitHub returns fewer commits than the PR has.
  """
  import Minions.Workflow.Store
  alias Minions.LocalGit.Command

  @url ~r{^https://github\.com/([\w.-]+/[\w.-]+)/pull/([1-9]\d*)(?:[/?#].*)?$}

  @doc "The evidence for `url`, read with `env` (the GitHub identity's environment)."
  def collect(url, env \\ []) do
    [_, repo, number] =
      Regex.run(@url, url) || fail("invalid_pr_url", "Expected a github.com pull request URL.")

    pull = "repos/#{repo}/pulls/#{number}"
    viewer = json(["user"], env)

    if not is_binary(viewer["login"]),
      do: fail("github_read_failed", "GitHub did not identify the signed-in gh account.")

    pr = json([pull], env)
    reviews = pages("#{pull}/reviews?per_page=100", env)
    inline = pages("#{pull}/comments?per_page=100", env)
    comments = pages("repos/#{repo}/issues/#{number}/comments?per_page=100", env)
    commits = pages("#{pull}/commits?per_page=100", env)
    after_pr = json([pull], env)

    if pr["head"]["sha"] != after_pr["head"]["sha"],
      do: fail("pr_changed", "PR head changed during collection. Run the check again.")

    if length(commits) != after_pr["commits"],
      do:
        fail(
          "incomplete_evidence",
          "GitHub returned only part of the PR's commits, so the check can't be complete."
        )

    %{
      "complete" => true,
      "collected_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "viewer" => Map.take(viewer, ["login", "id", "name"]),
      "pr" =>
        pr
        |> Map.take(["number", "title", "state", "body"])
        |> Map.merge(%{
          "url" => pr["html_url"],
          "repository" => repo,
          "head_sha" => pr["head"]["sha"],
          "branch" => pr["head"]["ref"],
          "author_login" => login(pr["user"])
        }),
      "reviews" =>
        for review <- reviews do
          review
          |> Map.take(~w(id body state submitted_at html_url commit_id))
          |> Map.put("login", login(review["user"]))
        end,
      "inline_comments" =>
        for comment <- inline do
          comment
          |> Map.take(
            ~w(id pull_request_review_id in_reply_to_id body created_at updated_at html_url path diff_hunk commit_id original_commit_id)
          )
          |> Map.put("login", login(comment["user"]))
        end,
      "discussion_comments" =>
        for comment <- comments do
          comment
          |> Map.take(~w(id body created_at updated_at html_url))
          |> Map.put("login", login(comment["user"]))
        end,
      "commits" =>
        for commit <- commits do
          commit["commit"]
          |> Map.take(~w(message author committer))
          |> Map.merge(%{
            "sha" => commit["sha"],
            "url" => commit["html_url"],
            "author_login" => login(commit["author"]),
            "committer_login" => login(commit["committer"])
          })
        end
    }
  end

  defp login(%{"login" => login}), do: login
  defp login(_), do: nil

  # gh --paginate --slurp returns one array per page.
  defp pages(endpoint, env), do: [endpoint, "--paginate", "--slurp"] |> json(env) |> Enum.concat()

  defp json(args, env) do
    runner = Application.get_env(:minions, :pr_evidence_command, &Command.run/3)

    case runner.("gh", ["api", "--hostname", "github.com" | args],
           timeout: 120_000,
           env: env,
           stderr: :on_failure
         ) do
      {output, 0} ->
        Jason.decode!(output)

      {output, _status} ->
        raise Minions.Workflow.Error,
          code: "github_read_failed",
          detail:
            "Could not read the PR's review history. Check gh authentication and PR access.",
          output: output
    end
  end
end
