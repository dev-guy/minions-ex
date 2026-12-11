defmodule Minions.Workflow.Actions do
  import Minions.Workflow.Store
  require Ash.Query

  alias Minions.Workflow.{
    Ticket,
    Repository,
    ScanRoot,
    Checkout,
    WorkItem,
    WorkItemTicket,
    Reservation,
    PullRequest,
    ReviewCycle,
    Event
  }

  @statuses ~w(new ready in_development awaiting_testing ready_for_review awaiting_reviews reviews_returned addressing_reviews awaiting_human_approval approved ready_for_qa in_qa merged done)
  def statuses, do: @statuses
  def transitions, do: Map.new(@statuses, &{&1, @statuses -- [&1]})
  def allowed_transitions(item), do: @statuses -- [item.status]

  # Normalize legacy QA runs even if this process reloads before the data migration.
  def qa_completion_status(%{qa_resume_status: "waiting_for_approval"}),
    do: "awaiting_human_approval"

  def qa_completion_status(%{qa_resume_status: status})
      when status in [
             "ready_for_review",
             "awaiting_reviews",
             "reviews_returned",
             "addressing_reviews",
             "awaiting_human_approval",
             "approved"
           ],
      do: status

  def qa_completion_status(_item), do: "ready_for_review"

  def run(:browse_scan_roots, args, _actor),
    do: safely(fn -> Minions.LocalGit.WorkspaceCheckouts.browse_scan_roots(args.path) end)

  def run(:browse_workspace_checkout, args, _actor),
    do: safely(fn -> Minions.LocalGit.WorkspaceCheckouts.browse(args.path) end)

  def run(:create_workspace_checkout, args, _actor),
    do:
      safely(fn ->
        Minions.LocalGit.WorkspaceCheckouts.create_directory(args.parent, args.name)
      end)

  def run(:add_workspace_checkout, args, _actor) do
    safely(fn ->
      checkout = Minions.LocalGit.WorkspaceCheckouts.add(args.path)
      %{id: checkout.id, path: checkout.path}
    end)
  end

  def run(:clone_workspace_checkout, args, _actor) do
    safely(fn ->
      checkout =
        Minions.LocalGit.WorkspaceCheckouts.clone_into(
          args.parent,
          args.name,
          args.repository_id
        )

      %{id: checkout.id, path: checkout.path}
    end)
  end

  def run(:prepare_workspace_checkout, args, _actor) do
    safely(fn ->
      checkout =
        Minions.LocalGit.WorkspaceCheckouts.prepare(args.path, Map.get(args, :repository_id))

      %{id: checkout.id, path: checkout.path}
    end)
  end

  def run(:start_ticket_workspace, args, actor) do
    safely(fn ->
      get(Ticket, args.ticket_id)

      checkout =
        Minions.LocalGit.WorkspaceCheckouts.prepare(args.path, Map.get(args, :repository_id))

      {:ok, result} =
        transaction(fn ->
          execute(:reserve_existing_checkout, %{
            ticket_id: args.ticket_id,
            checkout_id: checkout.id,
            work_item_id: Map.get(args, :work_item_id),
            create_new: Map.get(args, :create_new, false),
            actor_id: actor.id
          })
        end)

      result
    end)
  end

  def run(:user_session, _, actor) do
    safely(fn ->
      Minions.Integrations.Linear.session(actor)
      |> Map.put(:terminal_settings, %{
        font_family: actor.terminal_font_family,
        font_size: actor.terminal_font_size
      })
    end)
  end

  def run(:configure_linear_api_key, args, actor),
    do: safely(fn -> Minions.Integrations.Linear.configure_api_key(actor, args.api_key) end)

  def run(:refresh_linear_ticket, args, actor),
    do: safely(fn -> Minions.Integrations.Linear.refresh_ticket(actor, args.ticket_id) end)

  def run(:search_linear, args, actor),
    do:
      safely(fn ->
        Minions.Integrations.Linear.search(
          actor,
          args.term,
          Map.get(args, :after_cursor),
          Map.get(args, :source, "auto"),
          Map.get(args, :team_prefix),
          Map.take(args, [:assignee_ids, :cycle_ids, :status_ids, :team_prefixes])
        )
      end)

  def run(:linear_teams, _, actor),
    do: safely(fn -> Minions.Integrations.Linear.teams(actor) end)

  def run(:linear_search_options, args, actor),
    do:
      safely(fn ->
        Minions.Integrations.Linear.search_options(
          actor,
          args.kind,
          case Map.get(args, :team_prefixes) do
            teams when teams in [nil, []] -> Map.get(args, :team_prefix)
            teams -> teams
          end
        )
      end)

  def run(:linear_ticket_titles, args, actor),
    do: safely(fn -> Minions.Integrations.Linear.ticket_titles(actor, args.identifiers) end)

  def run(:track_linear_ticket, args, actor),
    do: safely(fn -> Minions.Integrations.Linear.track(actor, args.issue_id) end)

  def run(:add_work_item_ticket, args, actor) do
    safely(fn ->
      get(WorkItem, args.work_item_id)
      ticket = linear_ticket(actor, args.issue_id)

      {:ok, result} =
        transaction(fn ->
          execute(:add_work_item_ticket, %{
            work_item_id: args.work_item_id,
            ticket_id: ticket.(),
            actor_id: actor.id
          })
        end)

      result
    end)
  end

  # Makes a Linear issue the work item's primary ticket, adding it to the work
  # item first when it isn't already there.
  def run(:set_primary_work_item_ticket, args, actor) do
    safely(fn ->
      get(WorkItem, args.work_item_id)
      ticket = linear_ticket(actor, args.issue_id)

      {:ok, result} =
        transaction(fn ->
          ticket_id = ticket.()
          base = %{work_item_id: args.work_item_id, ticket_id: ticket_id, actor_id: actor.id}
          execute(:add_work_item_ticket, base)
          execute(:set_primary_work_item_ticket, base)
        end)

      result
    end)
  end

  def run(:reservation_work_items, args, _actor) do
    safely(fn ->
      checkout = get(Checkout, args.checkout_id)
      info = Minions.LocalGit.Discovery.validate!(checkout)

      choices =
        case find(Ticket, linear_id: args.issue_id) do
          nil -> []
          ticket -> reusable_work_items(ticket, checkout) |> reservation_choices(info)
        end

      %{work_items: choices}
    end)
  end

  def run(:reserve_linear_checkout, args, actor) do
    safely(fn ->
      cached = find(Ticket, linear_id: args.issue_id)
      issue = if is_nil(cached), do: Minions.Integrations.Linear.fetch_issue(actor, args.issue_id)

      {:ok, result} =
        transaction(fn ->
          ticket = cached || Minions.Integrations.Linear.track_issue(issue)

          execute(:reserve_existing_checkout, %{
            ticket_id: ticket.id,
            checkout_id: args.checkout_id,
            work_item_id: Map.get(args, :work_item_id),
            create_new: Map.get(args, :create_new, false),
            actor_id: actor.id
          })
        end)

      result
    end)
  end

  def run(action, args, actor)
      when action in [
             :transition,
             :request_reviews,
             :record_review,
             :reserve_checkout,
             :reserve_existing_checkout,
             :release_checkout,
             :set_owner,
             :set_priority,
             :delete_ticket,
             :remove_work_item_ticket
           ] do
    safely(fn ->
      {:ok, result} = transaction(fn -> execute(action, Map.put(args, :actor_id, actor.id)) end)
      result
    end)
  end

  def run(action, args, _actor), do: run(action, args)

  def run(:configure_linear_workspace, args),
    do: safely(fn -> Minions.Integrations.Linear.configure_workspace(args.workspace) end)

  def run(:configure_linear, args),
    do:
      safely(fn -> Minions.Integrations.Linear.configure(args.client_id, args.client_secret) end)

  def run(:rescan, _), do: safely(fn -> Minions.LocalGit.Discovery.scan() end)

  def run(:refresh_git_state, args),
    do:
      safely(fn -> Minions.LocalGit.Discovery.refresh_git_state(Map.get(args, :force, false)) end)

  def run(:refresh_checkout, %{checkout_id: id}) do
    safely(fn ->
      checkout = Minions.LocalGit.Discovery.refresh_known_checkout(id)
      if !checkout.available, do: fail("invalid_checkout", checkout.error)

      failures = Minions.Integrations.GitHub.sync_checkouts([checkout])
      current = get(Checkout, id)

      if failures > 0,
        do:
          fail(
            "checkout_refresh_failed",
            current.pr_error || "GitHub refresh failed. Try again."
          )

      if current.branch != checkout.branch || current.repository_id != checkout.repository_id,
        do: fail("checkout_changed", "This checkout changed during refresh. Try again.")

      %{}
    end)
  end

  def run(:refresh_work_item_pull_request, %{work_item_id: id}) do
    safely(fn ->
      Minions.Integrations.GitHub.refresh_work_item(get(WorkItem, id))
      %{}
    end)
  end

  def run(:reconcile_branch, args),
    do: safely(fn -> Minions.LocalGit.Prepare.reconcile(args.work_item_id) end)

  def run(:prepare_branch, args),
    do: safely(fn -> Minions.LocalGit.Prepare.run(args.work_item_id) end)

  def run(:sync_github, _), do: safely(fn -> Minions.Integrations.GitHub.sync() end)

  def run(:pull_request_titles, %{urls: urls}),
    do: safely(fn -> Minions.Integrations.GitHub.pull_request_titles(urls) end)

  def run(:recommendations, _), do: safely(fn -> Minions.Workflow.Recommendations.all() end)
  def run(:development_helper, %{work_item_id: id}), do: safely(fn -> helper(id) end)

  def run(action, args),
    do:
      safely(fn ->
        {:ok, result} = transaction(fn -> execute(action, args) end)
        result
      end)

  # Fetches an uncached Linear issue outside the transaction; the returned
  # function tracks it inside the transaction and returns its ticket id.
  defp linear_ticket(actor, issue_id) do
    cached = find(Ticket, linear_id: issue_id)
    issue = if is_nil(cached), do: Minions.Integrations.Linear.fetch_issue(actor, issue_id)
    fn -> (cached || Minions.Integrations.Linear.track_issue(issue)).id end
  end

  defp safely(fun) do
    {:ok, fun.()}
  rescue
    error in [Minions.Workflow.Error, Ash.Error.Invalid] -> {:error, error}
  end

  defp execute(:configure_review_agent, args) do
    harness = Minions.Agents.Harnesses.get!(args.harness)
    profile = args.profile

    cond do
      profile == "plain" ->
        :ok

      profile == "review_check" ->
        unless Minions.Agents.Harnesses.capabilities(harness.key).pr_assessment,
          do: fail("invalid_profile", "#{harness.label} can't run pull request assessments.")

      Minions.Agents.SkillDefinition.key?(profile) ->
        :ok

      true ->
        fail("invalid_profile", "Choose a configured action profile.")
    end

    unless args.effort in harness.efforts,
      do: fail("invalid_effort", "Choose a reasoning effort #{harness.label} supports.")

    Minions.Agents.Profiles.save!(harness, profile, args.model, args.effort)
    Minions.Workflow.Model.remember!(harness, args.model)
    %{}
  end

  # connect true installs the hooks, false removes them; either way, or with no
  # argument, it answers whether they are installed and where.
  defp execute(:antigravity_inbox, args) do
    case Map.get(args, :connect) do
      true -> Minions.Agents.AntigravityHooks.install()
      false -> Minions.Agents.AntigravityHooks.uninstall()
      nil -> :ok
    end

    Minions.Agents.Harnesses.invalidate()

    %{
      connected: Minions.Agents.AntigravityHooks.installed?(),
      path: Minions.Agents.AntigravityHooks.path()
    }
  end

  # Only an enabled harness that can assess pull requests.
  defp execute(:set_review_check_harness, %{harness: key}) do
    harness = Minions.Agents.Harnesses.enabled!(key)

    unless Minions.Agents.Harnesses.capabilities(harness.key).pr_assessment,
      do: fail("unknown_harness", "#{harness.label} can't run pull request assessments.")

    upsert(Minions.Workflow.ReviewCheckSettings, [name: "default"], %{harness: harness.key})

    %{}
  end

  defp execute(:update_checkout_comment, args) do
    checkout = get(Checkout, args.checkout_id)
    update(checkout, %{comment: args[:comment]})
    %{}
  end

  defp execute(:rename_checkout, args) do
    checkout = get(Checkout, args.checkout_id)
    title = String.trim(args.title)
    if title == "", do: fail("title_required", "Enter a checkout title.")
    update(checkout, %{title: title})
    %{}
  end

  defp execute(:remove_checkout, %{checkout_id: id}) do
    checkout = get(Checkout, id)

    if find(Reservation, checkout_id: id, released_at: nil),
      do:
        fail(
          "checkout_reserved",
          "Unreserve this checkout before removing it."
        )

    update(checkout, %{removed_at: now()})
    %{}
  end

  defp execute(:restore_checkout, %{checkout_id: id}) do
    update(get(Checkout, id), %{removed_at: nil})
    %{}
  end

  defp execute(:set_priority, args) do
    item = get(WorkItem, args.work_item_id)
    update(item, %{priority: args.priority})

    event(item, "priority_updated", %{
      actor: Map.get(args, :actor_id, "local_user"),
      evidence: %{priority: args.priority}
    })

    %{}
  end

  defp execute(:set_owner, args) do
    item = get(WorkItem, args.work_item_id)
    if String.trim(args.owner) == "", do: fail("owner_required", "Enter an action owner.")
    update(item, %{owner: args.owner})

    event(item, "owner_updated", %{
      actor: Map.get(args, :actor_id, "local_user"),
      evidence: %{owner: args.owner}
    })

    %{}
  end

  defp execute(:add_scan_root, %{path: path}) do
    path = Minions.LocalGit.Paths.canonical!(path)
    if not File.dir?(path), do: fail("invalid_root", "Choose an existing directory.")
    root = upsert(ScanRoot, [path: path], %{path: path, enabled: true})
    %{id: root.id}
  end

  defp execute(:update_scan_root, %{id: id, enabled: enabled}) do
    update(get(ScanRoot, id), %{enabled: enabled})
    %{}
  end

  defp execute(:remove_scan_root, %{id: id}) do
    Ash.destroy!(get(ScanRoot, id))
    %{}
  end

  defp execute(:add_work_item_ticket, args) do
    item = get(WorkItem, args.work_item_id)
    ticket = get(Ticket, args.ticket_id)

    if ticket.id != item.ticket_id &&
         is_nil(find(WorkItemTicket, work_item_id: item.id, ticket_id: ticket.id)) do
      create(WorkItemTicket, %{work_item_id: item.id, ticket_id: ticket.id})

      event(item, "ticket_added", %{
        actor: Map.get(args, :actor_id, "local_user"),
        evidence: %{ticket_id: ticket.id, identifier: ticket.identifier}
      })
    end

    %{}
  end

  defp execute(:delete_ticket, %{ticket_id: ticket_id}) do
    ticket = get(Ticket, ticket_id)

    items =
      WorkItem
      |> Ash.Query.filter(ticket_id == ^ticket_id or exists(additional_tickets, id == ^ticket_id))
      |> Ash.read!()

    item_ids = Enum.map(items, & &1.id)

    if Reservation |> Ash.Query.filter(work_item_id in ^item_ids) |> Ash.exists?(),
      do:
        fail(
          "ticket_has_reservations",
          "Tickets with current or past reservations cannot be deleted."
        )

    items
    |> Enum.filter(&(&1.ticket_id == ticket_id))
    |> Enum.each(&delete_ticket_work_item/1)

    WorkItemTicket
    |> Ash.Query.filter(ticket_id == ^ticket_id)
    |> Ash.read!()
    |> Enum.each(&Ash.destroy!/1)

    Ash.destroy!(ticket)
    %{}
  end

  defp execute(:remove_work_item_ticket, args) do
    item = get(WorkItem, args.work_item_id)

    if args.ticket_id == item.ticket_id,
      do: fail("primary_ticket", "The primary ticket cannot be removed from this work item.")

    if link = find(WorkItemTicket, work_item_id: item.id, ticket_id: args.ticket_id) do
      Ash.destroy!(link)

      event(item, "ticket_removed", %{
        actor: Map.get(args, :actor_id, "local_user"),
        evidence: %{ticket_id: args.ticket_id}
      })
    end

    %{}
  end

  # Swaps the primary ticket with one of the work item's additional tickets;
  # the former primary stays on the work item as an additional ticket.
  defp execute(:set_primary_work_item_ticket, args) do
    item = get(WorkItem, args.work_item_id)

    if args.ticket_id != item.ticket_id do
      link =
        find(WorkItemTicket, work_item_id: item.id, ticket_id: args.ticket_id) ||
          fail(
            "not_work_item_ticket",
            "Add the ticket to this work item before making it primary."
          )

      previous = item.ticket_id
      Ash.destroy!(link)
      update(item, %{ticket_id: args.ticket_id})
      create(WorkItemTicket, %{work_item_id: item.id, ticket_id: previous})

      event(item, "primary_ticket_changed", %{
        actor: Map.get(args, :actor_id, "local_user"),
        evidence: %{previous_ticket_id: previous, ticket_id: args.ticket_id}
      })
    end

    %{}
  end

  defp execute(:create_work_item, args) do
    get(Ticket, args.ticket_id)
    get(Repository, args.repository_id)
    item = create(WorkItem, %{ticket_id: args.ticket_id, repository_id: args.repository_id})
    %{id: item.id}
  end

  defp execute(:reserve_existing_checkout, args) do
    ticket = get(Ticket, args.ticket_id)
    checkout = get(Checkout, args.checkout_id)

    if is_nil(checkout.repository_id),
      do: fail("repository_required", "Ticket reservations require a GitHub checkout.")

    if checkout.removed_at,
      do: fail("checkout_removed", "Restore this checkout before reserving it.")

    if find(Reservation, checkout_id: checkout.id, released_at: nil),
      do: fail("checkout_reserved", "This checkout is already reserved.")

    info = Minions.LocalGit.Discovery.validate!(checkout)

    case reservation_work_item(ticket, checkout, info, args) do
      {:choose, choices} ->
        %{requires_work_item_choice: true, work_items: choices}

      {mode, item} when mode in [:new, :reuse] ->
        if item.preparation == "running",
          do: fail("preparation_running", "Branch preparation is running. Wait for it to finish.")

        result =
          execute(:reserve_checkout, %{
            work_item_id: item.id,
            checkout_id: checkout.id,
            actor_id: args.actor_id
          })

        if mode == :new, do: update(item, %{branch: info.branch})
        Map.put(result, :work_item_id, item.id)
    end
  end

  defp execute(:reserve_checkout, args) do
    item = get(WorkItem, args.work_item_id)
    checkout = get(Checkout, args.checkout_id)

    if checkout.removed_at,
      do: fail("checkout_removed", "Restore this checkout before reserving it.")

    if item.repository_id != checkout.repository_id,
      do: fail("wrong_repository", "Choose a checkout of this repository.")

    if active_reservation(item.id),
      do: fail("already_reserved", "Unreserve this work item's current checkout first.")

    if find(Reservation, checkout_id: checkout.id, released_at: nil),
      do: fail("checkout_reserved", "This checkout is already reserved.")

    info = Minions.LocalGit.Discovery.validate!(checkout)
    actor = Map.get(args, :actor_id, "local_user")

    reservation =
      create(Reservation, %{work_item_id: item.id, checkout_id: checkout.id, actor: actor})

    event(item, "checkout_reserved", %{
      actor: Map.get(args, :actor_id, "local_user"),
      evidence: %{
        path: checkout.path,
        checkout_id: checkout.id,
        branch: info.branch,
        reservation_id: reservation.id
      }
    })

    %{id: reservation.id}
  end

  defp execute(:release_checkout, %{work_item_id: id} = args) do
    item = get(WorkItem, id)

    reservation =
      active_reservation(id) || fail("not_reserved", "No reserved checkout to unreserve.")

    if item.preparation == "running",
      do: fail("preparation_running", "Branch preparation is running. Wait for it to finish.")

    open_sessions = Minions.Agents.CheckoutSessions.open_count(reservation.checkout_id)

    stop_sessions = Map.get(args, :stop_open_sessions, false)

    if open_sessions > 0 && !Map.get(args, :confirm_open_sessions, false) && !stop_sessions do
      %{requires_session_confirmation: true, open_sessions: open_sessions}
    else
      if stop_sessions,
        do: Minions.Agents.CheckoutSessions.stop_owned(reservation.checkout_id, args.actor_id)

      update(reservation, %{released_at: now()})

      event(item, "checkout_released", %{
        actor: Map.get(args, :actor_id, "local_user"),
        evidence: %{reservation_id: reservation.id}
      })

      %{}
    end
  end

  defp execute(:transition, args) do
    item = get(WorkItem, args.work_item_id)

    if item.status != args.expected_status,
      do: fail("stale_status", "Status changed. Refresh before changing status.")

    if args.target not in @statuses,
      do: fail("invalid_transition", "Choose a known workflow status.")

    pr = find(PullRequest, work_item_id: item.id)

    testing =
      cond do
        item.status == "in_qa" and args.target == qa_completion_status(item) ->
          "passed"

        item.status == "awaiting_testing" and args.target == "ready_for_review" ->
          "passed"

        item.status in ["awaiting_testing", "in_qa"] and args.target == "in_development" ->
          "failed"

        args.target in ["awaiting_testing", "ready_for_qa"] ->
          "pending"

        args.target == "in_development" ->
          "not_run"

        true ->
          item.testing
      end

    qa_resume_status =
      cond do
        args.target == "ready_for_qa" ->
          if item.status in ["in_development", "awaiting_testing"],
            do: "ready_for_review",
            else: item.status

        args.target == "in_qa" ->
          item.qa_resume_status

        true ->
          nil
      end

    if item.status == "ready_for_review" && args.target == "awaiting_reviews",
      do: start_review_cycle(item, [])

    update(item, %{status: args.target, testing: testing, qa_resume_status: qa_resume_status})

    if args.target in ["reviews_returned", "in_development", "approved"] do
      if cycle = current_cycle(item.id),
        do: update(cycle, %{completed_at: cycle.completed_at || now()})
    end

    event(item, "status_changed", %{
      actor: Map.get(args, :actor_id, "local_user"),
      new_status: args.target,
      rationale: Map.get(args, :rationale),
      evidence: %{pr_state: pr && pr.state, head_sha: pr && pr.head_sha, testing: testing}
    })

    %{}
  end

  defp execute(:request_reviews, args) do
    item = get(WorkItem, args.work_item_id)

    if item.status not in ["ready_for_review", "awaiting_reviews"],
      do:
        fail(
          "testing_required",
          "Complete implementation and pass testing before requesting reviews."
        )

    reviewers =
      args.reviewers |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq()

    if reviewers == [],
      do:
        fail(
          "reviewers_required",
          "Specify at least one expected reviewer (GitHub login or external name)."
        )

    previous = current_cycle(item.id)

    cycle =
      case {item.status, previous} do
        {"awaiting_reviews", %{completed_at: nil, expected_reviewers: []} = cycle} ->
          update(cycle, %{expected_reviewers: reviewers})

        {"awaiting_reviews", %{completed_at: nil}} ->
          fail("reviewers_registered", "This round already tracks reviewers.")

        _ ->
          start_review_cycle(item, reviewers)
      end

    update(item, %{status: "awaiting_reviews"})

    kind =
      if item.status == "awaiting_reviews", do: "reviewers_registered", else: "reviews_requested"

    event(item, kind, %{
      actor: Map.get(args, :actor_id, "local_user"),
      new_status: "awaiting_reviews",
      evidence: %{cycle_id: cycle.id, reviewers: reviewers}
    })

    %{id: cycle.id}
  end

  defp execute(:record_review, args) do
    cycle = get(ReviewCycle, args.cycle_id)

    if args.reviewer not in cycle.expected_reviewers,
      do: fail("unexpected_reviewer", "Reviewer must be registered in this cycle.")

    if args.decision not in ["APPROVED", "CHANGES_REQUESTED", "COMMENTED"],
      do: fail("invalid_decision", "Choose a supported review decision.")

    if String.trim(args.rationale) == "",
      do: fail("rationale_required", "Describe the review evidence.")

    reviews =
      Map.put(cycle.manual_reviews, args.reviewer, %{
        decision: args.decision,
        rationale: args.rationale,
        at: now()
      })

    update(cycle, %{manual_reviews: reviews})

    event(get(WorkItem, cycle.work_item_id), "manual_review", %{
      actor: Map.get(args, :actor_id, "local_user"),
      rationale: args.rationale,
      evidence: %{cycle_id: cycle.id, reviewer: args.reviewer, decision: args.decision}
    })

    %{}
  end

  defp execute(:link_pull_request, args) do
    result = Minions.Integrations.GitHub.link(args.work_item_id, args.number)

    # A checkout reserved on this branch shows the work item's PR.
    if reservation = find(Reservation, work_item_id: args.work_item_id, released_at: nil),
      do:
        Minions.Integrations.GitHub.sync_checkouts([
          get(Checkout, reservation.checkout_id)
        ])

    result
  end

  defp execute(:branch_pull_requests, %{work_item_id: id}) when is_binary(id) do
    item = get(WorkItem, id)

    %{
      pull_requests:
        Minions.Integrations.GitHub.branch_pull_requests(
          item.repository_id,
          item.branch,
          Minions.Integrations.GitHubIdentity.env(item)
        )
    }
  end

  defp execute(:branch_pull_requests, %{checkout_id: id}) when is_binary(id) do
    checkout = get(Checkout, id)

    %{
      pull_requests:
        if(checkout.repository_id,
          do:
            Minions.Integrations.GitHub.branch_pull_requests(
              checkout.repository_id,
              checkout.branch,
              Minions.Integrations.GitHubIdentity.env(checkout)
            ),
          else: []
        )
    }
  end

  defp execute(:github_accounts, _args),
    do: %{accounts: Minions.Integrations.GitHubIdentity.accounts()}

  defp execute(:set_github_identity, args) do
    login =
      case Map.get(args, :github_login) do
        blank when blank in [nil, ""] -> nil
        login -> Minions.Integrations.GitHubIdentity.validate!(login)
      end

    record =
      case args do
        %{work_item_id: id} when is_binary(id) -> get(WorkItem, id)
        %{repository_id: id} when is_binary(id) -> get(Repository, id)
        _ -> fail("invalid_target", "Choose a repository or work item.")
      end

    update(record, %{github_login: login})
    %{}
  end

  defp execute(:choose_checkout_pull_request, args),
    do: Minions.Integrations.GitHub.choose_checkout_pull_request(args.checkout_id, args.number)

  defp delete_ticket_work_item(item) do
    links =
      WorkItemTicket
      |> Ash.Query.filter(work_item_id == ^item.id)
      |> Ash.Query.sort(ticket_id: :asc)
      |> Ash.read!()

    case links do
      [replacement | _] ->
        update(item, %{ticket_id: replacement.ticket_id})
        Ash.destroy!(replacement)

      [] ->
        for resource <- [Event, ReviewCycle, PullRequest] do
          resource
          |> Ash.Query.filter(work_item_id == ^item.id)
          |> Ash.read!()
          |> Enum.each(&Ash.destroy!/1)
        end

        Ash.destroy!(item)
    end
  end

  defp start_review_cycle(item, reviewers) do
    previous = current_cycle(item.id)
    pr = find(PullRequest, work_item_id: item.id)

    create(ReviewCycle, %{
      work_item_id: item.id,
      sequence: if(previous, do: previous.sequence + 1, else: 1),
      head_sha: pr && pr.head_sha,
      expected_reviewers: reviewers
    })
  end

  defp reservation_work_item(ticket, checkout, info, args) do
    selected_id = Map.get(args, :work_item_id)
    create_new? = Map.get(args, :create_new, false)

    if selected_id && create_new?,
      do: fail("invalid_work_item_choice", "Choose an existing work item or create a new one.")

    candidates = reusable_work_items(ticket, checkout)

    cond do
      selected_id ->
        item =
          Enum.find(candidates, &(&1.id == selected_id)) ||
            fail(
              "work_item_unavailable",
              "This work item is no longer available. Choose another or create a new one."
            )

        {:reuse, item}

      create_new? || candidates == [] ->
        {:new, create(WorkItem, %{ticket_id: ticket.id, repository_id: checkout.repository_id})}

      true ->
        {:choose, reservation_choices(candidates, info)}
    end
  end

  defp reusable_work_items(ticket, checkout) do
    WorkItem
    |> Ash.Query.filter(
      repository_id == ^checkout.repository_id and
        (ticket_id == ^ticket.id or exists(additional_tickets, id == ^ticket.id)) and
        not exists(active_reservation, true)
    )
    |> Ash.Query.sort(inserted_at: :desc, id: :asc)
    |> Ash.read!()
  end

  defp reservation_choices(candidates, info) do
    ids = Enum.map(candidates, & &1.id)

    prs =
      PullRequest
      |> Ash.Query.filter(work_item_id in ^ids)
      |> Ash.read!()
      |> Map.new(&{&1.work_item_id, &1})

    Enum.map(candidates, fn item ->
      pr = Map.get(prs, item.id)

      %{
        id: item.id,
        branch: item.branch,
        status: item.status,
        inserted_at: item.inserted_at,
        pull_request: pr && %{number: pr.number, url: pr.url, title: pr.title, state: pr.state},
        unavailable_reason: reservation_unavailable_reason(item),
        branch_mismatch: not is_nil(item.branch) and item.branch != info.branch
      }
    end)
  end

  defp reservation_unavailable_reason(%{preparation: "running"}),
    do: "Branch preparation is running."

  defp reservation_unavailable_reason(_item), do: nil

  def active_reservation(id), do: find(Reservation, work_item_id: id, released_at: nil)

  def current_cycle(id) do
    all(ReviewCycle)
    |> Enum.filter(&(&1.work_item_id == id))
    |> Enum.max_by(& &1.sequence, fn -> nil end)
  end

  def event(item, kind, attrs \\ %{}) do
    create(
      Event,
      Map.merge(
        %{
          work_item_id: item.id,
          kind: kind,
          previous_status: item.status,
          new_status: item.status
        },
        attrs
      )
    )
  end

  defp helper(id) do
    item = get(WorkItem, id)
    ticket = get(Ticket, item.ticket_id)
    repository = get(Repository, item.repository_id)
    reservation = active_reservation(id) || fail("not_reserved", "Reserve a checkout first.")
    checkout = get(Checkout, reservation.checkout_id)
    additional = Ash.load!(item, :additional_tickets).additional_tickets

    ticket_context =
      Enum.map_join([ticket | additional], "\n", fn t -> "#{t.identifier}: #{t.title}" end)

    %{
      text:
        "#{ticket_context}\nPrimary ticket: #{ticket.identifier}\nRepository: #{repository.name}\nCheckout: #{checkout.path}\nBranch: #{item.branch || "Not prepared"}\n\nOpen a terminal in this checkout. Verify the branch and working tree. Open your agent and provide the ticket context. When you begin, manually mark Development Started in the application."
    }
  end
end
