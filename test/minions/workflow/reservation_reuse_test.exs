defmodule Minions.ReservationReuseTest do
  use Minions.DataCase, async: false

  alias Minions.Workflow.{
    Actions,
    Commands,
    Store,
    Ticket,
    WorkItem,
    WorkingDirectory,
    Reservation,
    PullRequest,
    WorkItemTicket
  }

  alias Minions.Agents.{Session, ShellSession, ActionRun, DirectorySessions}
  alias Minions.LocalGit.{Command, Paths}

  setup do
    root = Path.join(System.tmp_dir!(), "minions-reuse-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    root = Paths.canonical!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    Store.create(Minions.Workflow.ScanRoot, %{path: root})

    repo =
      Store.create(Minions.Workflow.Repository, %{
        name: "example/reuse",
        remote: "https://github.com/example/reuse.git"
      })

    [original, target] =
      for {name, branch} <- [{"original", "work-branch"}, {"target", "checkout-branch"}] do
        path = Path.join(root, name)
        File.mkdir_p!(path)
        Command.git!(path, ["init", "-b", branch])

        Command.git!(path, [
          "-c",
          "user.name=Test",
          "-c",
          "user.email=test@example.com",
          "commit",
          "--allow-empty",
          "-m",
          "Initial"
        ])

        Command.git!(path, ["remote", "add", "origin", repo.remote])

        Store.create(WorkingDirectory, %{
          path: path,
          branch: branch,
          kind: "clone",
          repository_id: repo.id
        })
      end

    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "reuse@example.test"})
    ticket = ticket("REUSE-1")
    additional = ticket("REUSE-2")

    item =
      Store.create(WorkItem, %{
        ticket_id: ticket.id,
        repository_id: repo.id,
        branch: "work-branch",
        status: "addressing_reviews",
        priority: 2,
        owner: "Developer",
        testing: "passed",
        preparation: "succeeded"
      })

    Store.create(WorkItemTicket, %{work_item_id: item.id, ticket_id: additional.id})

    reservation =
      Store.create(Reservation, %{
        work_item_id: item.id,
        directory_id: original.id,
        comment: "Original checkout notes"
      })

    pr =
      Store.create(PullRequest, %{
        work_item_id: item.id,
        number: 7,
        url: "https://github.com/example/reuse/pull/7",
        title: "Reuse reservations",
        state: "OPEN",
        head: "work-branch",
        head_sha: String.duplicate("a", 40)
      })

    %{
      owner: owner,
      ticket: ticket,
      additional: additional,
      item: item,
      original: original,
      target: target,
      reservation: reservation,
      pr: pr
    }
  end

  test "offers every unreserved primary or additional work item with branch, PR and status",
       ctx do
    unreserve(ctx)

    second =
      Store.create(WorkItem, %{
        ticket_id: ctx.additional.id,
        repository_id: ctx.item.repository_id,
        branch: "second-branch"
      })

    Store.create(WorkItemTicket, %{work_item_id: second.id, ticket_id: ctx.ticket.id})

    reserved =
      Store.create(WorkItem, %{ticket_id: ctx.ticket.id, repository_id: ctx.item.repository_id})

    Store.create(Reservation, %{work_item_id: reserved.id, directory_id: ctx.original.id})

    other_repo =
      Store.create(Minions.Workflow.Repository, %{
        name: "example/other",
        remote: "https://github.com/example/other.git"
      })

    Store.create(WorkItem, %{ticket_id: ctx.ticket.id, repository_id: other_repo.id})

    assert {:ok, %{requires_work_item_choice: true, work_items: choices}} = reserve(ctx)
    assert Enum.sort(Enum.map(choices, & &1.id)) == Enum.sort([ctx.item.id, second.id])
    existing = Enum.find(choices, &(&1.id == ctx.item.id))
    assert existing.branch == "work-branch"
    assert existing.status == "addressing_reviews"

    assert existing.pull_request == %{
             number: 7,
             url: ctx.pr.url,
             title: "Reuse reservations",
             state: "OPEN"
           }

    assert existing.branch_mismatch
    assert is_nil(Actions.active_reservation(ctx.item.id))
    assert length(Store.all(WorkItem)) == 4
  end

  test "reusing a work item changes only its reservation, even when chosen through an additional ticket",
       ctx do
    unreserve(ctx)
    before = Store.get(WorkItem, ctx.item.id)

    assert {:ok, %{work_item_id: id}} =
             reserve(ctx, %{issue_id: ctx.additional.linear_id, work_item_id: ctx.item.id})

    assert id == ctx.item.id
    assert Actions.active_reservation(id).directory_id == ctx.target.id
    after_move = Store.get(WorkItem, id)

    for key <- [
          :branch,
          :status,
          :priority,
          :owner,
          :testing,
          :preparation,
          :ticket_id,
          :inserted_at,
          :updated_at
        ] do
      assert Map.get(after_move, key) == Map.get(before, key)
    end

    assert Store.get(PullRequest, ctx.pr.id).head_sha == ctx.pr.head_sha
    assert [link] = Store.all(WorkItemTicket)
    assert link.ticket_id == ctx.additional.id
    assert Store.get(Reservation, ctx.reservation.id).comment == "Original checkout notes"
    assert Store.get(Reservation, ctx.reservation.id).released_at
    assert Command.git!(ctx.original.path, ["branch", "--show-current"]) == "work-branch"
    assert Command.git!(ctx.target.path, ["branch", "--show-current"]) == "checkout-branch"
  end

  test "declining reuse creates a fresh work item for the same ticket and repository", ctx do
    unreserve(ctx)
    assert {:ok, %{work_item_id: id}} = reserve(ctx, %{create_new: true})
    refute id == ctx.item.id
    fresh = Store.get(WorkItem, id)
    assert fresh.ticket_id == ctx.ticket.id
    assert fresh.repository_id == ctx.item.repository_id
    assert fresh.status == "new"
    assert fresh.branch == "checkout-branch"
    assert fresh.preparation == nil
    assert length(Store.all(WorkItem)) == 2
    assert Store.get(WorkItem, ctx.item.id).status == "addressing_reviews"
    assert Store.get(PullRequest, ctx.pr.id).work_item_id == ctx.item.id
  end

  test "the chooser lookup is read-only and never imports a remote ticket", ctx do
    unreserve(ctx)

    for issue_id <- [ctx.ticket.linear_id, ctx.additional.linear_id, Ash.UUID.generate()] do
      assert {:ok, %{work_items: choices}} =
               Commands
               |> Ash.ActionInput.for_action(
                 :reservation_work_items,
                 %{issue_id: issue_id, directory_id: ctx.target.id},
                 actor: ctx.owner
               )
               |> Ash.run_action()

      if issue_id in [ctx.ticket.linear_id, ctx.additional.linear_id] do
        assert [%{id: id, branch: "work-branch", status: "addressing_reviews"}] = choices
        assert id == ctx.item.id
      else
        assert choices == []
      end
    end

    assert length(Store.all(Ticket)) == 2
    assert length(Store.all(WorkItem)) == 1
    assert length(Store.all(Reservation)) == 1
    assert is_nil(Actions.active_reservation(ctx.item.id))
  end

  test "a reserved work item is not offered and cannot be explicitly reused", ctx do
    assert {:error, %{errors: [%{code: "work_item_unavailable"}]}} =
             reserve(ctx, %{work_item_id: ctx.item.id})

    assert Actions.active_reservation(ctx.item.id).directory_id == ctx.original.id
    assert length(Store.all(Reservation)) == 1
    assert {:ok, %{work_item_id: id}} = reserve(ctx)
    refute id == ctx.item.id
  end

  test "a stale choice is rejected after the work item is reserved elsewhere", ctx do
    unreserve(ctx)
    assert {:ok, %{requires_work_item_choice: true}} = reserve(ctx)
    Store.create(Reservation, %{work_item_id: ctx.item.id, directory_id: ctx.original.id})

    assert {:error, %{errors: [%{code: "work_item_unavailable"}]}} =
             reserve(ctx, %{work_item_id: ctx.item.id})

    assert Actions.active_reservation(ctx.item.id).directory_id == ctx.original.id
    assert length(Store.all(WorkItem)) == 1
  end

  test "unrelated choices and contradictory choices cannot reserve a directory", ctx do
    unreserve(ctx)

    unrelated =
      Store.create(WorkItem, %{
        ticket_id: ticket("REUSE-3").id,
        repository_id: ctx.item.repository_id
      })

    assert {:error, %{errors: [%{code: "work_item_unavailable"}]}} =
             reserve(ctx, %{work_item_id: unrelated.id})

    assert {:error, %{errors: [%{code: "invalid_work_item_choice"}]}} =
             reserve(ctx, %{work_item_id: ctx.item.id, create_new: true})

    assert is_nil(Actions.active_reservation(ctx.item.id))
  end

  test "unreserving warns about open sessions and leaves both session kinds in the original directory",
       ctx do
    agent =
      Store.create(Session, %{
        owner_id: ctx.owner.id,
        reservation_id: ctx.reservation.id,
        tmux_name: "test-agent"
      })

    Store.create(ActionRun, %{
      session_id: agent.id,
      skill: "codex",
      status: "exited",
      model: "test",
      effort: "medium",
      inputs: %{}
    })

    shell =
      Store.create(ShellSession, %{
        owner_id: ctx.owner.id,
        directory_id: ctx.original.id,
        tmux_name: "test-shell",
        name: "Server"
      })

    assert {:ok, %{requires_session_confirmation: true, open_sessions: 2}} =
             Actions.run(:release_directory, %{work_item_id: ctx.item.id}, ctx.owner)

    assert is_nil(Store.get(Reservation, ctx.reservation.id).released_at)

    assert {:ok, %{}} =
             Actions.run(
               :release_directory,
               %{work_item_id: ctx.item.id, confirm_open_sessions: true},
               ctx.owner
             )

    assert {:ok, %{work_item_id: id}} = reserve(ctx, %{work_item_id: ctx.item.id})
    assert id == ctx.item.id
    assert DirectorySessions.open_count(ctx.original.id) == 2
    assert DirectorySessions.open_count(ctx.target.id) == 0
    assert Store.get(ShellSession, shell.id).directory_id == ctx.original.id
    assert Store.get(Session, agent.id).reservation_id == ctx.reservation.id
    assert is_nil(Store.get(Session, agent.id).closed_at)

    assert {:ok, %{directory_id: directory_id, work_item_id: ^id}} =
             Minions.Agents.Actions.run("attach", %{"session_id" => agent.id}, ctx.owner)

    assert directory_id == ctx.original.id

    assert {:ok, %{runs: [%{directory_id: ^directory_id}]}} =
             Minions.Agents.Actions.run("list", %{}, ctx.owner)
  end

  test "unreserving can stop the actor's open sessions and leaves other accounts' sessions running",
       ctx do
    agent =
      Store.create(Session, %{
        owner_id: ctx.owner.id,
        reservation_id: ctx.reservation.id,
        tmux_name: "test-stop-agent"
      })

    run =
      Store.create(ActionRun, %{
        session_id: agent.id,
        skill: "codex",
        status: "running",
        model: "test",
        effort: "medium",
        inputs: %{}
      })

    shell =
      Store.create(ShellSession, %{
        owner_id: ctx.owner.id,
        directory_id: ctx.original.id,
        tmux_name: "test-stop-shell",
        name: "Server"
      })

    other = Ash.Seed.seed!(Minions.Accounts.User, %{email: "other-reuse@example.test"})

    others_shell =
      Store.create(ShellSession, %{
        owner_id: other.id,
        directory_id: ctx.original.id,
        tmux_name: "test-other-shell",
        name: "Other"
      })

    assert {:ok, %{}} =
             Actions.run(
               :release_directory,
               %{work_item_id: ctx.item.id, stop_open_sessions: true},
               ctx.owner
             )

    refute is_nil(Store.get(Reservation, ctx.reservation.id).released_at)
    refute is_nil(Store.get(Session, agent.id).closed_at)
    assert Store.get(ActionRun, run.id).status == "stopped"
    refute is_nil(Store.get(ShellSession, shell.id).closed_at)
    assert is_nil(Store.get(ShellSession, others_shell.id).closed_at)
    assert DirectorySessions.open_count(ctx.original.id) == 1
  end

  defp ticket(identifier),
    do:
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: identifier,
        title: "Reservation reuse"
      })

  defp unreserve(ctx),
    do:
      assert({:ok, _} = Actions.run(:release_directory, %{work_item_id: ctx.item.id}, ctx.owner))

  defp reserve(ctx, overrides \\ %{}) do
    Commands
    |> Ash.ActionInput.for_action(
      :reserve_linear_directory,
      Map.merge(%{issue_id: ctx.ticket.linear_id, directory_id: ctx.target.id}, overrides),
      actor: ctx.owner
    )
    |> Ash.run_action()
  end
end
