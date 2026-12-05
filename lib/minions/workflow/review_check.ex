defmodule Minions.Workflow.ReviewCheck do
  @moduledoc """
  On-demand agent review accounting for a PR, stored on its PrReport. A check starts
  from a work item or from a directory with a PR, so a PR needs no Linear ticket to
  be checked; it runs as that work item's or directory's GitHub identity.
  """
  import Minions.Workflow.Store
  alias Minions.Workflow.{WorkItem, Repository, PullRequest, PrReport, WorkingDirectory}
  alias Minions.Integrations.{GitHubIdentity, ReviewCheckWorker}

  @active_seconds 1200
  @defaults %{
    "codex" => %{model: "gpt-5.6-sol", effort: "medium"},
    "claude" => %{model: "claude-opus-5-5", effort: "medium"}
  }

  @doc "The agent that runs PR health checks: codex (the default) or claude."
  def agent do
    case find(Minions.Workflow.AgentSettings, name: "review_check") do
      %{harness: "claude"} -> "claude"
      _ -> "codex"
    end
  end

  # Each agent keeps its own model and effort.
  def profile("claude"), do: "claude_review_check"
  def profile("codex"), do: "review_check"

  @doc "The report for a PR URL, created on first use."
  def report!(url) do
    url = String.downcase(url)
    find(PrReport, url: url) || create(PrReport, %{url: url})
  end

  def report(url), do: find(PrReport, url: String.downcase(url))

  @doc "Queues a check of a work item's PR, or of `{:directory, id}`'s PR."
  def enqueue(subject, params \\ %{}) do
    # Also starts the queue on an already-running development server after code reload.
    :ok = Oban.start_queue(queue: :review_checks, limit: 1, local_only: true)

    transaction(fn ->
      {kind, record} = subject!(subject)
      target = target(record)
      report = report!(target.url)

      if running?(report) do
        %{already_running: true}
      else
        token = Ash.UUID.generate()

        update(report, %{
          review_check_token: token,
          review_check_status: "running",
          review_check_started_at: now(),
          review_check_error: nil,
          review_check_output: nil
        })

        agent = agent()
        settings = find(Minions.Workflow.AgentSettings, name: profile(agent))
        defaults = @defaults[agent]

        options =
          Minions.Agents.LaunchOptions.resolve(
            %{
              model: if(settings, do: settings.model, else: defaults.model),
              effort: if(settings, do: settings.effort, else: defaults.effort)
            },
            params
          )

        # Claude's CLI has no "ultra" effort.
        if agent == "claude" and options.effort == "ultra",
          do: fail("invalid_effort", "Choose a reasoning effort Claude supports.")

        Minions.Agents.Harness.remember_model!(options.model, agent)

        %{
          subject: kind,
          subject_id: record.id,
          token: token,
          pr_url: target.url,
          branch: target.branch,
          agent: agent,
          # Pinned, so a retry assesses with the prompt the check started with.
          instructions: Minions.Workflow.PromptSettings.pr_assessment(),
          model: options.model,
          effort: options.effort,
          yolo: options.yolo,
          additional_prompt: Minions.Agents.LaunchOptions.additional_prompt(params)
        }
        |> ReviewCheckWorker.new()
        |> Oban.insert!()

        %{already_running: false}
      end
    end)
  rescue
    error in [Minions.Workflow.Error, Ash.Error.Invalid] -> {:error, error}
  end

  defp subject!({:directory, id}), do: {"directory", get(WorkingDirectory, id)}
  defp subject!(id) when is_binary(id), do: {"work_item", get(WorkItem, id)}

  # Jobs queued before checks could start from a directory name only a work item.
  defp subject_from_args(%{"subject" => "directory", "subject_id" => id}),
    do: get(WorkingDirectory, id)

  defp subject_from_args(%{"subject_id" => id}), do: get(WorkItem, id)
  defp subject_from_args(%{"work_item_id" => id}), do: get(WorkItem, id)

  defp running?(%{review_check_status: "running", review_check_started_at: started})
       when not is_nil(started),
       do: DateTime.diff(now(), started) < @active_seconds

  defp running?(_), do: false

  # The work item's linked PR is its only PR. A directory may have moved on to
  # another branch, so its PR never stands in for the work item's.
  def target(%WorkingDirectory{} = directory) do
    if is_nil(directory.pr_url) || directory.pr_error,
      do:
        fail(
          "no_pr",
          directory.pr_error || "This directory has no PR. Refresh it or choose its PR first."
        )

    %{url: directory.pr_url, branch: directory.branch}
  end

  def target(item) do
    pr = find(PullRequest, work_item_id: item.id)
    repo = get(Repository, item.repository_id)

    if is_nil(pr),
      do: fail("no_pr", "No PR is linked to this work item. Choose its PR first.")

    %{url: "https://github.com/#{repo.name}/pull/#{pr.number}", branch: pr.head}
  end

  def perform(%{"token" => token, "pr_url" => url} = args) do
    subject = subject_from_args(args)
    report = report(url)

    if report && report.review_check_token == token do
      result =
        Minions.Integrations.CodexReviewCheck.run(url,
          model: args["model"],
          effort: args["effort"],
          # Jobs queued with a skill, before the assessment prompt, use the current prompt.
          instructions: args["instructions"],
          yolo: Map.get(args, "yolo", false),
          additional_prompt: Map.get(args, "additional_prompt", ""),
          env: GitHubIdentity.env(subject),
          # Jobs queued before the agent became configurable ran on Codex.
          agent: Map.get(args, "agent", "codex")
        )

      transaction(fn ->
        current = report(url)

        if current.review_check_token == token do
          target = target(reload(subject))

          if String.downcase(target.url) != String.downcase(url) ||
               target.branch != args["branch"] || result.branch != args["branch"],
             do: fail("pr_changed", "The PR or its branch changed. Run the check again.")

          attrs = %{
            review_check_status: "complete",
            review_check_text: result.text,
            review_check_actionable: result.actionable,
            review_check_reviewers: result.reviewers,
            review_check_error: nil,
            review_check_login: result.login,
            review_check_head_sha: result.head_sha,
            review_checked_at: result.checked_at
          }

          # A long review must not overwrite a newer automatic GitHub snapshot.
          attrs =
            if is_nil(current.pr_health_checked_at) ||
                 DateTime.compare(current.pr_health_checked_at, result.checked_at) != :gt do
              Map.merge(attrs, %{
                review_check_has_merge_conflicts: result.has_merge_conflicts,
                review_check_checks_passed: result.checks_passed,
                review_check_failed_checks: result.failed_checks,
                pr_health_checked_at: result.checked_at,
                pr_health_head_sha: result.head_sha
              })
            else
              attrs
            end

          update(current, attrs)
        end
      end)
    end

    :ok
  rescue
    error -> record_failure(args["pr_url"], args["token"], error)
  end

  defp reload(%WorkingDirectory{id: id}), do: get(WorkingDirectory, id)
  defp reload(%WorkItem{id: id}), do: get(WorkItem, id)

  defp record_failure(url, token, error) do
    detail =
      case error do
        %Minions.Workflow.Error{} -> Exception.message(error)
        _ -> "Review check failed. Check gh and agent authentication, then try again."
      end

    transaction(fn ->
      report = url && report(url)

      if report && report.review_check_token == token,
        do:
          update(report, %{
            review_check_status: "failed",
            review_check_error: detail,
            review_check_output: Map.get(error, :output)
          })
    end)

    {:error, detail}
  end
end
