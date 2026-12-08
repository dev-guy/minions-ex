defmodule Minions.Integrations.PrHealth do
  @moduledoc """
  Refreshes the checks and merge conflicts on PR reports through gh, without running
  an agent. Covers work items' open PRs and directories' open PRs, Linear ticket or not.
  """
  import Minions.Workflow.Store
  alias Minions.Workflow.{PullRequest, ReviewCheck, WorkItem, WorkingDirectory}
  alias Minions.LocalGit.Command

  @finished ["MERGED", "CLOSED"]

  @doc "Refreshes each open PR once, as the first work item or directory showing it."
  def sync(items, directories \\ []) do
    (Enum.filter(items, &open_pr?/1) ++ Enum.filter(directories, &open_pr?/1))
    |> Enum.uniq_by(&url/1)
    |> Enum.reduce(0, fn subject, failures ->
      try do
        refresh(subject)
        failures
      rescue
        _error in Minions.Workflow.Error -> failures + 1
      end
    end)
  end

  # Merged and closed PRs have no checks or conflicts worth refreshing.
  defp open_pr?(%WorkingDirectory{} = directory),
    do: directory.pr_url && is_nil(directory.pr_error) && directory.pr_state not in @finished

  defp open_pr?(item) do
    case find(PullRequest, work_item_id: item.id) do
      nil -> false
      pr -> pr.state not in @finished
    end
  end

  defp url(subject), do: subject |> ReviewCheck.target() |> Map.fetch!(:url) |> String.downcase()

  def refresh(subject) do
    target =
      try do
        ReviewCheck.target(subject)
      rescue
        error in Minions.Workflow.Error ->
          if error.code == "no_pr", do: nil, else: reraise(error, __STACKTRACE__)
      end

    if target do
      status = fetch(target.url, Minions.Integrations.GitHubIdentity.env(subject))

      transaction(fn ->
        if ReviewCheck.target(reload(subject)) != target || status.branch != target.branch,
          do: fail("pr_changed", "The PR or its branch changed during refresh.")

        update(ReviewCheck.report!(target.url), %{
          review_check_has_merge_conflicts: status.has_merge_conflicts,
          review_check_checks_passed: status.checks_passed,
          review_check_failed_checks: status.failed_checks,
          pr_health_checked_at: now(),
          pr_health_head_sha: status.head_sha
        })
      end)
    end
  end

  defp reload(%WorkingDirectory{id: id}), do: get(WorkingDirectory, id)
  defp reload(%WorkItem{id: id}), do: get(WorkItem, id)

  def fetch(url, env) do
    [_, repo, number] =
      Regex.run(~r{^https://github\.com/([\w.-]+/[\w.-]+)/pull/([1-9]\d*)$}, url)

    endpoint = "repos/#{repo}/pulls/#{number}"
    pr = json([endpoint], env)
    head = pr["head"]["sha"]

    checks =
      pages(
        "repos/#{repo}/commits/#{head}/check-runs?filter=latest&per_page=100",
        "check_runs",
        env
      )

    statuses = pages("repos/#{repo}/commits/#{head}/status?per_page=100", "statuses", env)
    after_pr = json([endpoint], env)

    if head != after_pr["head"]["sha"],
      do: fail("pr_changed", "PR head changed during refresh. Try again.")

    failed_checks =
      for(
        check <- checks,
        check["status"] == "completed" &&
          check["conclusion"] in ["failure", "timed_out", "action_required", "startup_failure"],
        do: check["name"]
      ) ++
        for status <- statuses, status["state"] in ["error", "failure"], do: status["context"]

    %{
      has_merge_conflicts: conflicts(after_pr["mergeable"]),
      checks_passed: failed_checks == [],
      failed_checks: failed_checks |> Enum.uniq() |> Enum.sort_by(&String.downcase/1),
      head_sha: head,
      branch: after_pr["head"]["ref"]
    }
  end

  defp conflicts(true), do: false
  defp conflicts(false), do: true
  defp conflicts(_), do: nil

  defp pages(endpoint, key, env) do
    json([endpoint, "--paginate", "--slurp"], env)
    |> Enum.flat_map(&Map.fetch!(&1, key))
  end

  defp json(args, env) do
    runner = Application.get_env(:minions, :pr_health_command, &Command.run/3)

    case runner.("gh", ["api", "--hostname", "github.com" | args],
           timeout: 120_000,
           env: env,
           stderr: :on_failure
         ) do
      {output, 0} ->
        Jason.decode!(output)

      _ ->
        fail(
          "github_read_failed",
          "Could not refresh PR checks and conflicts. Check gh authentication and PR access."
        )
    end
  end
end
