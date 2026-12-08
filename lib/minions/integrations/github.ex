defmodule Minions.Integrations.GitHub do
  import Minions.Workflow.Store
  require Ash.Query

  alias Minions.Workflow.{
    WorkItem,
    Repository,
    PullRequest,
    Integration,
    Actions,
    Reservation,
    WorkingDirectory
  }

  alias Minions.LocalGit.Command
  alias Minions.Integrations.GitHubIdentity

  @choose_message "Several PRs match this branch. Choose one."
  @fields "number,url,title,state,isDraft,headRefName,headRefOid,reviewDecision,reviews,comments,mergedAt"

  def sync_directories(directories) do
    directories = Enum.reject(directories, &is_nil(&1.repository_id))

    Enum.reduce(directories, 0, fn directory, failures ->
      try do
        repo = get(Repository, directory.repository_id)
        env = GitHubIdentity.env(directory)

        lookup =
          Application.get_env(:minions, :directory_pr_lookup, &directory_prs(&1, &2, env))

        prs =
          if directory.branch && !default_branch?(repo, directory.branch),
            do: lookup.(repo.name, directory.branch),
            else: []

        chosen = choose(prs, directory_choice(directory))

        attrs =
          case chosen do
            {:ok, pr} ->
              approvals =
                pr
                |> Map.get("approvalReviews", [])
                |> Enum.filter(&(&1["state"] == "APPROVED"))
                |> Enum.map(fn review ->
                  %{
                    login: get_in(review, ["author", "login"]) || "Deleted user",
                    approved_at: review["submittedAt"]
                  }
                end)

              %{
                pr_url: pr["url"],
                pr_number: pr["number"],
                pr_title: pr["title"],
                pr_body: pr["body"],
                pr_state: pr["state"],
                pr_draft: pr["isDraft"],
                pr_error: nil,
                pr_review_decision: pr["reviewDecision"],
                pr_approvals: approvals,
                pr_approval_synced_at: now()
              }

            :none ->
              empty_directory_pr()

            :ambiguous ->
              Map.put(empty_directory_pr(), :pr_error, @choose_message)
          end

        save_directory_pr(directory, attrs)

        follow_checkout(
          directory,
          repo,
          case chosen do
            {:ok, pr} -> pr["number"]
            _ -> nil
          end
        )

        failures
      rescue
        error in Minions.Workflow.Error ->
          save_directory_pr(
            directory,
            Map.put(empty_directory_pr(), :pr_error, Exception.message(error))
          )

          failures + 1
      end
    end)
  end

  @doc """
  Picks a branch's PR. A pinned number wins while it is still one of the branch's
  PRs. Otherwise a PR is picked only when that is unambiguous: the only open PR, or
  the only PR at all.
  """
  def choose(prs, pinned \\ nil) do
    case Enum.find(prs, &(pinned && &1["number"] == pinned)) do
      nil ->
        case {Enum.filter(prs, &(&1["state"] == "OPEN")), prs} do
          {[pr], _} -> {:ok, pr}
          {[], [pr]} -> {:ok, pr}
          {[], []} -> :none
          _ -> :ambiguous
        end

      pr ->
        {:ok, pr}
    end
  end

  # PRs whose head is the default branch come from forks and say nothing about
  # a local checkout of it.
  def default_branch?(repo, branch), do: branch in [repo.default_branch, "main", "master"]

  # A directory reserved on its work item's branch shows the work item's PR.
  # Otherwise it keeps the PR chosen for it, if any.
  defp directory_choice(directory) do
    reservation = find(Reservation, directory_id: directory.id, released_at: nil)
    pr = reservation && find(PullRequest, work_item_id: reservation.work_item_id)

    if pr && pr.head == directory.branch, do: pr.number, else: directory.pr_choice
  end

  @doc "The PRs on a work item's or directory's branch, newest first, for choosing one."
  def branch_pull_requests(repository_id, branch, env) do
    repo = get(Repository, repository_id)

    if is_nil(branch) || default_branch?(repo, branch) do
      []
    else
      json(
        [
          "pr",
          "list",
          "--repo",
          repo.name,
          "--head",
          branch,
          "--state",
          "all",
          "--limit",
          "100",
          "--json",
          "number,title,state,url,isDraft,updatedAt"
        ],
        env
      )
      |> Enum.sort_by(& &1["updatedAt"], :desc)
    end
  end

  def choose_directory_pull_request(directory_id, number) do
    directory = get(WorkingDirectory, directory_id)

    if is_nil(directory.repository_id) || is_nil(directory.branch),
      do: fail("no_branch", "This directory has no branch to choose a PR for.")

    if number not in Enum.map(
         branch_pull_requests(
           directory.repository_id,
           directory.branch,
           GitHubIdentity.env(directory)
         ),
         & &1["number"]
       ),
       do: fail("invalid_pr", "PR ##{number} is not on branch #{directory.branch}.")

    update(directory, %{pr_choice: number})

    if sync_directories([get(WorkingDirectory, directory_id)]) > 0,
      do: fail("github_read_failed", get(WorkingDirectory, directory_id).pr_error)

    %{}
  end

  # A reservation can start before the checkout moves to the ticket's branch, so a
  # work item not yet anchored to its own work follows its reserved checkout: same
  # branch, and that branch's PR. An open PR, or a branch named for one of the work
  # item's tickets, anchors it, so checking out another branch briefly (to test a
  # coworker's PR, say) never retargets it. A checkout on a branch named for one of
  # its tickets always wins, though: a stacked PR's work item starts on the base
  # branch, whose open PR would otherwise hold it there.
  defp follow_checkout(directory, repo, pr_number) do
    reservation = find(Reservation, directory_id: directory.id, released_at: nil)
    item = reservation && get(WorkItem, reservation.work_item_id)
    current = get(WorkingDirectory, directory.id)
    pr = item && find(PullRequest, work_item_id: item.id)

    if item && item.preparation != "running" && current.branch == directory.branch &&
         directory.branch && !default_branch?(repo, directory.branch) &&
         item.branch != directory.branch &&
         (!anchored?(item, pr) || own_branch?(item, directory.branch)) do
      update(item, %{branch: directory.branch})

      cond do
        pr && pr.head == directory.branch -> :ok
        pr_number -> link(item.id, pr_number)
        pr -> Ash.destroy!(pr)
        true -> :ok
      end
    end

    :ok
  end

  defp anchored?(item, pr) do
    (pr && pr.state not in ["MERGED", "CLOSED"]) ||
      (is_binary(item.branch) && item.branch in ticket_identifiers(item))
  end

  defp own_branch?(item, branch),
    do: branch in ticket_identifiers(item) and item.branch not in ticket_identifiers(item)

  defp ticket_identifiers(item) do
    additional =
      Minions.Workflow.WorkItemTicket
      |> Ash.Query.filter(work_item_id == ^item.id)
      |> Ash.read!()
      |> Enum.map(& &1.ticket_id)

    for id <- [item.ticket_id | additional],
        ticket = get(Minions.Workflow.Ticket, id),
        do: ticket.identifier
  end

  defp save_directory_pr(directory, attrs) do
    transaction(fn ->
      current = get(Minions.Workflow.WorkingDirectory, directory.id)

      if current.branch == directory.branch && current.repository_id == directory.repository_id,
        do: update(current, attrs)
    end)
  end

  # Keeps the user's PR choice, which still applies to this branch.
  defp empty_directory_pr,
    do: Map.delete(Minions.Workflow.WorkingDirectory.BranchPullRequest.cleared(), :pr_choice)

  defp directory_prs(repo, branch, env) do
    [owner, name] = String.split(repo, "/", parts: 2)

    query = """
    query($owner: String!, $name: String!, $branch: String!) {
      repository(owner: $owner, name: $name) {
        pullRequests(headRefName: $branch, first: 100, orderBy: {field: UPDATED_AT, direction: DESC}) {
          pageInfo { hasNextPage }
          nodes {
            number url title body state isDraft reviewDecision
            approvalReviews: latestOpinionatedReviews(first: 100) {
              pageInfo { hasNextPage }
              nodes { author { login } state submittedAt }
            }
          }
        }
      }
    }
    """

    result =
      json(
        [
          "api",
          "graphql",
          "-f",
          "query=" <> query,
          "-f",
          "owner=" <> owner,
          "-f",
          "name=" <> name,
          "-f",
          "branch=" <> branch
        ],
        env
      )

    connection = get_in(result, ["data", "repository", "pullRequests"])

    if is_nil(connection) || get_in(connection, ["pageInfo", "hasNextPage"]),
      do: fail("github_incomplete", "Could not get a complete PR approval snapshot.")

    Enum.map(connection["nodes"], fn pr ->
      reviews = pr["approvalReviews"]

      if get_in(reviews, ["pageInfo", "hasNextPage"]),
        do: fail("github_incomplete", "Too many reviewers for a complete approval snapshot.")

      Map.put(pr, "approvalReviews", reviews["nodes"])
    end)
  end

  def sync do
    try do
      # Each work item and directory acts as its own gh identity; this checks gh works.
      case command(["auth", "status", "--hostname", "github.com"]) do
        {_, 0} -> :ok
        _ -> fail("github_auth", "Run gh auth login in your terminal, then sync again.")
      end

      failures =
        Enum.reduce(all(WorkItem), 0, fn item, failures ->
          try do
            refresh_work_item(item)
            failures
          rescue
            e in Minions.Workflow.Error ->
              if pr = find(PullRequest, work_item_id: item.id),
                do: update(pr, %{error: Exception.message(e)})

              failures + 1
          end
        end)

      failures =
        failures +
          sync_directories(
            Enum.filter(all(WorkingDirectory), &(&1.available && is_nil(&1.removed_at)))
          )

      failures =
        failures +
          Minions.Integrations.PrHealth.sync(
            all(WorkItem),
            Enum.filter(all(WorkingDirectory), &(&1.available && is_nil(&1.removed_at)))
          )

      upsert(Integration, [name: "github"], %{
        name: "github",
        status: if(failures == 0, do: "connected", else: "error"),
        error:
          if(failures > 0,
            do:
              "#{failures} PR or directory lookups could not sync. Check access, rescan, or link the PR explicitly.",
            else: nil
          ),
        synced_at: now()
      })

      %{failed: failures}
    rescue
      e in Minions.Workflow.Error ->
        upsert(Integration, [name: "github"], %{
          name: "github",
          status: "error",
          error: Exception.message(e)
        })

        reraise e, __STACKTRACE__
    end
  end

  @doc "Refreshes the PR linked to `item`, or links one when its branch has exactly one."
  def refresh_work_item(item) do
    case find(PullRequest, work_item_id: item.id) do
      nil -> discover(item)
      %{state: state} = pr when state in ["MERGED", "CLOSED"] -> follow(item, pr)
      pr -> link(item.id, pr.number)
    end
  end

  # A finished PR stays linked until a new one is opened on the branch. Only work
  # items in a directory are checked, so finished work costs no GitHub calls.
  defp follow(item, pr) do
    if find(Reservation, work_item_id: item.id, released_at: nil) do
      prs = branch_pull_requests(item.repository_id, item.branch, GitHubIdentity.env(item))

      case Enum.filter(prs, &(&1["state"] == "OPEN")) do
        [open] -> link(item.id, open["number"])
        # A closed PR can be reopened; refresh it while nothing replaces it.
        [] when pr.state == "CLOSED" -> link(item.id, pr.number)
        _ -> :ok
      end
    else
      :ok
    end
  end

  defp discover(%{branch: nil}), do: :ok

  # Links a PR only when the choice is unambiguous; otherwise the user chooses one.
  defp discover(item) do
    case choose(branch_pull_requests(item.repository_id, item.branch, GitHubIdentity.env(item))) do
      {:ok, pr} -> link(item.id, pr["number"])
      _ -> :ok
    end
  end

  def link(id, number) do
    if number < 1, do: fail("invalid_pr", "Enter a positive PR number.")
    item = get(WorkItem, id)
    repo = get(Repository, item.repository_id)

    data =
      json(
        ["pr", "view", to_string(number), "--repo", repo.name, "--json", @fields],
        GitHubIdentity.env(item)
      )

    observe(id, data)
    %{}
  end

  def observe(id, data) do
    {:ok, result} =
      transaction(fn ->
        item = get(WorkItem, id)
        previous = find(PullRequest, work_item_id: id)

        attrs = %{
          work_item_id: id,
          number: data["number"],
          url: data["url"],
          title: data["title"],
          state: data["state"],
          draft: data["isDraft"],
          head: data["headRefName"],
          head_sha: data["headRefOid"],
          review_decision: data["reviewDecision"],
          reviews: data["reviews"] || [],
          last_comment_at: last_comment_at(data["comments"]),
          merged_at: data["mergedAt"],
          synced_at: now(),
          error: nil
        }

        pr = upsert(PullRequest, [work_item_id: id], attrs)

        if is_nil(previous) or previous.state != pr.state or previous.head_sha != pr.head_sha or
             previous.reviews != pr.reviews or previous.number != pr.number do
          Actions.event(item, "github_observed", %{
            source: "github",
            actor: "github",
            evidence: %{
              pr_number: pr.number,
              state: pr.state,
              head_sha: pr.head_sha,
              reviews: pr.reviews
            }
          })
        end

        pr
      end)

    result
  end

  defp last_comment_at(comments) when is_list(comments) do
    comments
    |> Enum.flat_map(fn comment ->
      case DateTime.from_iso8601(comment["createdAt"] || "") do
        {:ok, at, _} -> [at]
        _ -> []
      end
    end)
    |> Enum.max(DateTime, fn -> nil end)
  end

  defp last_comment_at(_), do: nil

  @pull_request_url ~r{^https://github\.com/([\w.-]+)/([\w.-]+)/pull/(\d+)$}

  @doc "PR titles by URL: saved PRs first, then GitHub for the rest."
  def pull_request_titles(urls) do
    urls = Enum.uniq(urls)

    saved =
      PullRequest
      |> Ash.Query.filter(url in ^urls and not is_nil(title))
      |> Ash.Query.select([:url, :title])
      |> Ash.read!()
      |> Map.new(&{&1.url, &1.title})

    remote =
      (urls -- Map.keys(saved))
      |> Enum.flat_map(fn url ->
        case Regex.run(@pull_request_url, url) do
          [_, owner, name, number] -> [{"#{owner}/#{name}", String.to_integer(number), url}]
          _ -> []
        end
      end)
      |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
      |> Enum.reduce(%{}, fn {repo, prs}, titles ->
        Map.merge(titles, remote_titles(repo, prs))
      end)

    %{titles: Map.merge(remote, saved)}
  end

  # One query per repository, acting as its saved identity when it has one.
  defp remote_titles(repo, prs) do
    [owner, name] = String.split(repo, "/")
    keys = Enum.with_index(prs, fn {number, url}, index -> {"p#{index}", number, url} end)

    fields =
      Enum.map_join(keys, " ", fn {key, number, _} ->
        "#{key}: pullRequest(number: #{number}) { title }"
      end)

    query =
      "query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { #{fields} } }"

    env = repo |> repository_named() |> GitHubIdentity.env()

    # Missing PRs fail gh's exit status but still print the ones found.
    {output, _status} =
      command(
        [
          "api",
          "graphql",
          "-f",
          "query=" <> query,
          "-f",
          "owner=" <> owner,
          "-f",
          "name=" <> name
        ],
        env,
        # Its JSON is read even when it fails, so gh's error text stays out.
        stderr_to_stdout: false
      )

    with {:ok, %{"data" => %{"repository" => %{} = found}}} <- Jason.decode(output) do
      for {key, _, url} <- keys,
          title = get_in(found, [key, "title"]),
          into: %{},
          do: {url, title}
    else
      _ -> %{}
    end
  rescue
    _ -> %{}
  end

  defp repository_named(name) do
    Repository
    |> Ash.Query.filter(fragment("lower(?)", name) == ^String.downcase(name))
    |> Ash.Query.limit(1)
    |> Ash.read!()
    |> List.first()
  end

  defp command(args, env \\ [], opts \\ [stderr: :on_failure]) do
    runner = Application.get_env(:minions, :github_command, &Command.run/3)
    runner.("gh", args, [env: env] ++ opts)
  end

  defp json(args, env) do
    case command(args, env) do
      {output, 0} ->
        Jason.decode!(output)

      _ ->
        fail(
          "github_read_failed",
          "GitHub read failed. Check gh auth status and repository/PR access."
        )
    end
  end
end
