defmodule Minions.Agents.ActionsTest do
  use Minions.DataCase, async: false
  import Phoenix.ChannelTest
  @endpoint MinionsWeb.Endpoint
  alias Minions.Agents.{Actions, ActionRun, Session}
  alias Minions.Workflow.{Repository, Reservation, Store, Ticket, Checkout, WorkItem}

  setup do
    alias Minions.SampleSkills

    SampleSkills.import!([
      SampleSkills.bot_review(),
      SampleSkills.implement(),
      SampleSkills.branch_task()
    ])

    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "agent-owner@example.test"})
    other = Ash.Seed.seed!(Minions.Accounts.User, %{email: "agent-other@example.test"})

    repo =
      Store.create(Repository, %{
        name: "example/webapp",
        remote: "https://github.com/example/webapp.git"
      })

    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "TEST-44",
        title: "Review"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id})

    checkout =
      Store.create(Checkout, %{
        path: "/tmp/agent-test",
        kind: "clone",
        repository_id: repo.id,
        branch: "TEST-44"
      })

    reservation = Store.create(Reservation, %{work_item_id: item.id, checkout_id: checkout.id})

    session =
      Store.create(Session, %{
        owner_id: owner.id,
        reservation_id: reservation.id,
        tmux_name: "agent-#{Ash.UUID.generate()}"
      })

    run =
      Store.create(ActionRun, %{
        session_id: session.id,
        skill: "my-skills:bot-review",
        agent: "codex",
        status: "exited",
        model: "test",
        effort: "medium",
        inputs: %{pr_url: "https://github.com/example/webapp/pull/1"}
      })

    %{
      owner: owner,
      other: other,
      item: item,
      reservation: reservation,
      session: session,
      run: run
    }
  end

  test "session listing and terminal tokens are owner scoped", ctx do
    checkout_id = ctx.reservation.checkout_id

    assert {:ok, %{runs: [], occupied_checkouts: [^checkout_id]}} =
             Actions.run("list", %{}, ctx.other)

    assert {:ok, %{runs: [%{session_id: id}], occupied_checkouts: []}} =
             Actions.run("list", %{}, ctx.owner)

    assert id == ctx.session.id

    assert {:error, %{code: "forbidden"}} =
             Actions.run("attach", %{"session_id" => id}, ctx.other)

    assert {:error, %{code: "unauthorized"}} = Actions.run("list", %{}, nil)
    assert {:ok, %{token: token}} = Actions.run("attach", %{"session_id" => id}, ctx.owner)

    assert {:ok, %{session_id: ^id, owner_id: owner_id}} =
             Phoenix.Token.verify(MinionsWeb.Endpoint, "agent-terminal", token, max_age: 60)

    assert owner_id == ctx.owner.id

    assert {:error, %{code: "forbidden"}} = Actions.run("stop", %{"session_id" => id}, ctx.other)
    Store.update(ctx.session, %{closed_at: Store.now()})
    assert {:ok, %{runs: [], occupied_checkouts: []}} = Actions.run("list", %{}, ctx.other)
  end

  test "command preview shows the launch's command line and typed prompt without starting", ctx do
    previous = Application.get_env(:minions, :agent_executables)
    Application.put_env(:minions, :agent_executables, %{"codex" => "/bin/sh"})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:minions, :agent_executables, previous),
        else: Application.delete_env(:minions, :agent_executables)
    end)

    params = %{
      "harness" => "codex",
      "checkout_id" => ctx.reservation.checkout_id,
      "model" => "test-model",
      "effort" => "medium",
      "yolo" => true,
      "additional_prompt" => "Don't stop."
    }

    assert {:ok, %{command: command, typed: typed}} =
             Actions.run("preview_command", params, ctx.owner)

    assert command =~ "/bin/sh"
    assert command =~ "--model test-model"
    assert command =~ "--dangerously-bypass-approvals-and-sandbox"
    assert command =~ "-C /tmp/agent-test"
    assert typed =~ "Don't stop."

    assert {:ok, %{runs: [_]}} = Actions.run("list", %{}, ctx.owner)

    assert {:error, %{code: "invalid_effort"}} =
             Actions.run("preview_command", Map.put(params, "effort", "nope"), ctx.owner)
  end

  test "checkout browser paginates newest first and hides manually stopped sessions", ctx do
    checkout_id = ctx.reservation.checkout_id

    for n <- 1..12 do
      session =
        Store.create(Session, %{
          owner_id: ctx.owner.id,
          checkout_id: checkout_id,
          tmux_name: "agent-#{Ash.UUID.generate()}"
        })
        |> Store.update(%{name: "Session #{n}", closed_at: Store.now()})

      Store.create(ActionRun, %{
        session_id: session.id,
        skill: "plain",
        agent: "codex",
        status: if(n == 12, do: "stopped", else: "interrupted"),
        model: "test",
        effort: "medium",
        inputs: %{"branch" => "TEST-44"}
      })
    end

    params = %{"checkout_id" => checkout_id}

    assert {:ok, %{rows: rows, has_more: true}} =
             Actions.run("checkout_conversations", params, ctx.owner)

    assert Enum.map(rows, & &1.name) == Enum.map(11..2//-1, &"Session #{&1}")
    assert Enum.all?(rows, &(&1.status == "interrupted" and is_nil(&1.ticket)))

    assert {:ok, %{rows: [%{name: "Session 1"}, %{session_id: original}], has_more: false}} =
             Actions.run("checkout_conversations", Map.put(params, "offset", 10), ctx.owner)

    assert original == ctx.session.id

    assert {:ok, %{rows: [%{name: "Session 12", status: "stopped"} | _]}} =
             Actions.run(
               "checkout_conversations",
               Map.put(params, "include_stopped", true),
               ctx.owner
             )

    assert {:ok, %{rows: [], has_more: false}} =
             Actions.run("checkout_conversations", params, ctx.other)

    assert {:error, %{code: "forbidden"}} =
             Actions.run("resume_conversation", %{"session_id" => original}, ctx.other)
  end

  test "checkout browser groups repeated launches, not distinct conversations", ctx do
    previous = Application.get_env(:minions, :agent_executables)
    Application.put_env(:minions, :agent_executables, %{"codex" => "/bin/sh"})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:minions, :agent_executables, previous),
        else: Application.delete_env(:minions, :agent_executables)
    end)

    conversation = Ash.UUID.generate()

    create_observed = fn id ->
      session =
        Store.create(Session, %{
          owner_id: ctx.owner.id,
          checkout_id: ctx.session.checkout_id,
          tmux_name: "agent-#{Ash.UUID.generate()}",
          launch_id: Ash.UUID.generate()
        })

      Store.create(ActionRun, %{
        session_id: session.id,
        skill: "plain",
        agent: "codex",
        status: "interrupted",
        model: "test",
        effort: "medium",
        inputs: %{"branch" => "TEST-44"}
      })

      assert {:ok, :inserted} =
               Minions.Agents.Notifications.ingest(%{
                 "schema_version" => 1,
                 "event_id" => Ash.UUID.generate(),
                 "provider" => "codex",
                 "kind" => "response_finished",
                 "launch_id" => session.launch_id,
                 "provider_session_id" => id,
                 "provider_event_key" => nil,
                 "occurred_at" => DateTime.to_iso8601(Store.now()),
                 "tool_label" => nil
               })

      session.id
    end

    older = create_observed.(conversation)
    different = create_observed.(Ash.UUID.generate())
    newer = create_observed.(conversation)

    assert {:ok, %{rows: rows}} =
             Actions.run(
               "checkout_conversations",
               %{"checkout_id" => ctx.session.checkout_id},
               ctx.owner
             )

    assert [
             %{session_id: ^newer, conversation_action: "resume"},
             %{session_id: ^different, conversation_action: "resume"} | _
           ] = rows

    refute Enum.any?(rows, &(&1.session_id == older))
    refute Enum.any?(rows, &Map.has_key?(&1, :provider_session_id))

    assert {:error, %{code: "stale_conversation"}} =
             Actions.run("resume_conversation", %{"session_id" => older}, ctx.owner)

    # The inbox resolves any launch to its conversation's newest one.
    checkout_id = ctx.session.checkout_id

    assert {:ok, %{rows: lookup}} =
             Actions.run(
               "session_conversations",
               %{"session_ids" => [older, different, "not-a-uuid"]},
               ctx.owner
             )

    assert [
             %{session_id: ^different, conversation_action: "resume"},
             %{session_id: ^newer, checkout_id: ^checkout_id, conversation_action: "resume"}
           ] = Enum.sort_by(lookup, &(&1.for_session_id != different))

    assert Enum.map(lookup, & &1.for_session_id) |> Enum.sort() == Enum.sort([older, different])

    assert {:ok, %{rows: []}} =
             Actions.run("session_conversations", %{"session_ids" => [older]}, ctx.other)

    # The Sessions table pages through each ended conversation's newest launch
    # to resume, even though tmux no longer has it.
    Application.put_env(:minions, :tmux_command, fn "tmux", _, _ ->
      {"no server running on x", 1}
    end)

    on_exit(fn -> Application.delete_env(:minions, :tmux_command) end)

    assert {:ok, %{sessions: listed, next_cursor: nil}} =
             Actions.run("closed_sessions", %{}, ctx.owner)

    closed = Map.new(listed, &{&1.app_session.session_id, &1})

    assert %{
             status: "Closed",
             conversation: %{conversation_action: "resume", checkout_id: ^checkout_id},
             mine: true
           } = closed[newer]

    assert closed[different]
    refute closed[older]

    assert {:ok, %{sessions: [], next_cursor: nil}} =
             Actions.run("closed_sessions", %{}, ctx.other)

    assert {:error, %{code: "invalid_cursor"}} =
             Actions.run("closed_sessions", %{"cursor" => -1}, ctx.owner)

    # The table's filters apply on the server, so matches fill the page.
    assert {:ok, %{sessions: []}} =
             Actions.run("closed_sessions", %{"name" => "no such session"}, ctx.owner)

    assert {:ok, %{sessions: []}} =
             Actions.run("closed_sessions", %{"checkout_ids" => []}, ctx.owner)

    assert {:ok, %{sessions: [_ | _]}} =
             Actions.run("closed_sessions", %{"checkout_ids" => [checkout_id]}, ctx.owner)

    assert {:ok, %{sessions: []}} =
             Actions.run("closed_sessions", %{"ticket" => "NOPE-1"}, ctx.owner)

    assert {:ok, %{sessions: [_ | _]}} =
             Actions.run(
               "closed_sessions",
               %{"ticket" => "NOPE-1", "ticket_checkout_ids" => [checkout_id]},
               ctx.owner
             )
  end

  test "workspace snapshot combines runs and open shells without exposing other owners", ctx do
    checkout_id = ctx.reservation.checkout_id

    shell =
      Store.create(Minions.Agents.ShellSession, %{
        name: "Owner shell",
        tmux_name: "shell-#{Ash.UUID.generate()}",
        checkout_id: checkout_id,
        owner_id: ctx.owner.id
      })

    other_shell =
      Store.create(Minions.Agents.ShellSession, %{
        name: "Other shell",
        tmux_name: "shell-#{Ash.UUID.generate()}",
        checkout_id: checkout_id,
        owner_id: ctx.other.id
      })

    assert {:ok, %{runs: [run], terminals: [terminal], occupied_checkouts: []}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :agent_action,
               %{operation: "workspace_sessions"},
               actor: ctx.owner
             )
             |> Ash.run_action()

    assert run.session_id == ctx.session.id
    assert terminal.session_id == shell.id
    assert terminal.checkout_id == checkout_id

    assert {:ok, %{runs: [], terminals: [other_terminal], occupied_checkouts: [^checkout_id]}} =
             Actions.run("workspace_sessions", %{}, ctx.other)

    assert other_terminal.session_id == other_shell.id
    Store.update(shell, %{closed_at: Store.now()})
    assert {:ok, %{terminals: []}} = Actions.run("workspace_sessions", %{}, ctx.owner)
    assert {:error, %{code: "unauthorized"}} = Actions.run("workspace_sessions", %{}, nil)
  end

  test "tmux management can stop another account's session and clear the checkout blocker", ctx do
    socket = "/tmp/test/#{Minions.Agents.Runtime.socket()}"
    Application.put_env(:minions, :tmux_socket_paths, [socket])

    Application.put_env(:minions, :tmux_command, fn "tmux", args, _ ->
      if "kill-session" in args,
        do: {"", 0},
        else: {"$0\t#{ctx.session.tmux_name}\t123\t0\t1700000000\t0\tcodex\t/tmp/agent-test", 0}
    end)

    on_exit(fn ->
      Application.delete_env(:minions, :tmux_socket_paths)
      Application.delete_env(:minions, :tmux_command)
    end)

    assert {:ok, %{sessions: [session]}} = Actions.run("list_tmux_sessions", %{}, ctx.other)
    assert session.user == "agent-owner@example.test"
    refute session.mine
    assert {:ok, %{sessions: [own_session]}} = Actions.run("list_tmux_sessions", %{}, ctx.owner)
    assert own_session.mine

    assert {:ok, %{stopped: true}} =
             Actions.run("stop_tmux_session", %{"token" => session.token}, ctx.other)

    assert Store.get(Session, ctx.session.id).closed_at
    assert Store.get(ActionRun, ctx.run.id).status == "stopped"
    assert {:ok, %{occupied_checkouts: []}} = Actions.run("list", %{}, ctx.other)
  end

  test "stale cleanup closes missing records and keeps live and newly created sessions", ctx do
    alias Minions.Agents.{Runtime, ShellSession}

    [stale, live, recent] =
      for name <- ["Missing shell", "Live shell", "Recent shell"] do
        Store.create(ShellSession, %{
          name: name,
          tmux_name: "shell-#{Ash.UUID.generate()}",
          checkout_id: ctx.reservation.checkout_id,
          owner_id: ctx.other.id
        })
      end

    Minions.Repo.query!(
      "UPDATE agent_sessions SET inserted_at = CURRENT_TIMESTAMP - INTERVAL '2 minutes'"
    )

    Minions.Repo.query!(
      "UPDATE shell_sessions SET inserted_at = CURRENT_TIMESTAMP - INTERVAL '2 minutes' WHERE tmux_name = ANY($1)",
      [[stale.tmux_name, live.tmux_name]]
    )

    socket = Runtime.socket()

    Application.put_env(:minions, :tmux_command, fn
      "tmux", ["-L", ^socket, "list-sessions", "-F", _format], _ -> {live.tmux_name, 0}
    end)

    on_exit(fn -> Application.delete_env(:minions, :tmux_command) end)
    Phoenix.PubSub.subscribe(Minions.PubSub, "agent:#{ctx.session.id}")

    assert {:ok, %{closed: 2}} = Actions.run("close_stale_sessions", %{}, ctx.other)
    assert_received :session_closed
    assert Store.get(Session, ctx.session.id).closed_at
    # Cleanup keeps how the run ended; only a manual stop records "stopped".
    assert Store.get(ActionRun, ctx.run.id).status == "exited"
    assert Store.get(ShellSession, stale.id).closed_at
    refute Store.get(ShellSession, live.id).closed_at
    refute Store.get(ShellSession, recent.id).closed_at
    refute Minions.Agents.CheckoutSessions.open_agent?(ctx.reservation.checkout_id)
    assert {:ok, %{closed: 0}} = Actions.run("close_stale_sessions", %{}, ctx.other)
    assert {:error, %{code: "unauthorized"}} = Actions.run("close_stale_sessions", %{}, nil)
  end

  test "stale cleanup distinguishes an unavailable server from a missing socket", ctx do
    Minions.Repo.query!(
      "UPDATE agent_sessions SET inserted_at = CURRENT_TIMESTAMP - INTERVAL '2 minutes'"
    )

    on_exit(fn -> Application.delete_env(:minions, :tmux_command) end)

    simulate_tmux_error = fn diagnostic ->
      Application.put_env(:minions, :tmux_command, fn
        "tmux", ["-L", socket, "list-sessions", "-F", _format], _ ->
          {"error connecting to /tmp/tmux-501/#{socket} (#{diagnostic})", 1}
      end)
    end

    simulate_tmux_error.("Permission denied")

    assert {:error, %{code: "tmux_unavailable"}} =
             Actions.run("close_stale_sessions", %{}, ctx.owner)

    refute Store.get(Session, ctx.session.id).closed_at

    simulate_tmux_error.("No such file or checkout")
    assert {:ok, %{closed: 1}} = Actions.run("close_stale_sessions", %{}, ctx.owner)
    assert Store.get(Session, ctx.session.id).closed_at
  end

  test "socket rejects forged tokens, non-loopback clients and closed sessions", ctx do
    assert {:ok, %{token: token}} =
             Actions.run("attach", %{"session_id" => ctx.session.id}, ctx.owner)

    local = %{peer_data: %{address: {127, 0, 0, 1}}}

    assert {:ok, _} =
             MinionsWeb.AgentSocket.connect(%{"token" => token}, %Phoenix.Socket{}, local)

    assert :error =
             MinionsWeb.AgentSocket.connect(%{"token" => token <> "x"}, %Phoenix.Socket{}, local)

    assert :error =
             MinionsWeb.AgentSocket.connect(%{"token" => token}, %Phoenix.Socket{}, %{
               peer_data: %{address: {10, 0, 0, 1}}
             })

    Store.update(ctx.reservation, %{released_at: Store.now()})

    assert {:ok, _} =
             MinionsWeb.AgentSocket.connect(%{"token" => token}, %Phoenix.Socket{}, local)

    assert {:ok, _} = Actions.run("attach", %{"session_id" => ctx.session.id}, ctx.owner)

    Store.update(ctx.session, %{closed_at: Store.now()})
    assert :error = MinionsWeb.AgentSocket.connect(%{"token" => token}, %Phoenix.Socket{}, local)

    assert {:error, %{code: "session_closed"}} =
             Actions.run("attach", %{"session_id" => ctx.session.id}, ctx.owner)
  end

  test "an open agent session requires an unreserve warning and prevents branch preparation",
       ctx do
    assert {:ok, %{requires_session_confirmation: true, open_sessions: 1}} =
             Minions.Workflow.Actions.run(
               :release_checkout,
               %{work_item_id: ctx.item.id},
               ctx.owner
             )

    assert {:error, %{code: "agent_active"}} =
             Minions.Workflow.Actions.run(
               :prepare_branch,
               %{work_item_id: ctx.item.id},
               ctx.owner
             )

    assert is_nil(Store.get(Reservation, ctx.reservation.id).released_at)
  end

  test "session names and colors are per-session metadata", ctx do
    params = %{"session_id" => ctx.session.id, "kind" => "agent"}

    assert {:ok, %{name: nil, color: color}} = Actions.run("list", %{}, ctx.owner) |> first_run()
    assert Minions.Agents.SessionColor.valid?(color)
    assert Store.get(Session, ctx.session.id).color == color

    assert {:error, %{code: "forbidden"}} =
             Actions.run("update_session", Map.put(params, "name", "PR review"), ctx.other)

    assert {:ok, %{name: "PR review", color: ^color}} =
             Actions.run("update_session", Map.put(params, "name", " PR review "), ctx.owner)

    assert {:ok, %{name: random}} =
             Actions.run("random_session_name", %{"current" => "PR review"}, ctx.owner)

    assert random not in [nil, "PR review"]

    assert {:ok, %{name: ^random, color: ^color}} =
             Actions.run("update_session", Map.put(params, "name", random), ctx.owner)

    assert {:ok, %{name: ^random, color: "#be185d"}} =
             Actions.run("update_session", Map.put(params, "color", "#be185d"), ctx.owner)

    for change <- [%{"color" => "#ffffff"}, %{"name" => "  "}, %{}] do
      assert {:error, _} = Actions.run("update_session", Map.merge(params, change), ctx.owner)
    end

    session = Store.get(Session, ctx.session.id)
    assert {session.name, session.color} == {random, "#be185d"}
    Store.update(session, %{closed_at: Store.now()})

    assert {:error, %{code: "session_closed"}} =
             Actions.run("update_session", Map.put(params, "name", "Late"), ctx.owner)
  end

  test "new sessions prefer colors unused in their checkout" do
    palette = Minions.Agents.SessionColor.palette()
    [last | used] = Enum.shuffle(palette)
    assert Minions.Agents.SessionColor.pick(used) == last
    assert Minions.Agents.SessionColor.pick(palette) in palette

    sessions =
      [%{checkout_id: "a", color: nil}, %{checkout_id: "a", color: nil}] ++
        Enum.map(used, &%{checkout_id: "b", color: &1}) ++ [%{checkout_id: "b", color: nil}]

    open_colors = fn checkout ->
      sessions
      |> Enum.filter(&(&1.checkout_id == checkout and &1.color))
      |> Enum.map(& &1.color)
    end

    assigned =
      Minions.Agents.SessionColor.assign_missing(sessions, &%{&1 | color: &2}, open_colors)

    assert [a1, a2 | _] = assigned
    assert a1.color != a2.color
    assert List.last(assigned).color == last
  end

  test "several open sessions can share a checkout and reservation", ctx do
    assert is_nil(ctx.session.closed_at)

    for owner <- [ctx.owner, ctx.other] do
      assert {:ok, _} =
               Ash.create(Session, %{
                 owner_id: owner.id,
                 reservation_id: ctx.reservation.id,
                 tmux_name: "agent-#{Ash.UUID.generate()}"
               })
    end

    assert Minions.Agents.CheckoutSessions.open_count(ctx.reservation.checkout_id) == 3
  end

  test "a session on an old reservation still prevents branch preparation in that checkout",
       ctx do
    Store.update(ctx.reservation, %{released_at: Store.now()})

    another =
      Store.create(WorkItem, %{
        ticket_id: ctx.item.ticket_id,
        repository_id: ctx.item.repository_id
      })

    Store.create(Reservation, %{
      work_item_id: another.id,
      checkout_id: ctx.reservation.checkout_id
    })

    assert {:error, %{code: "agent_active"}} =
             Minions.Workflow.Actions.run(:prepare_branch, %{work_item_id: another.id}, ctx.owner)

    assert Minions.Agents.CheckoutSessions.open_agent?(ctx.reservation.checkout_id)
  end

  test "a PR stored on another branch is refreshed, or unlinked, before the branch check",
       ctx do
    alias Minions.LocalGit.{Command, Paths}
    root = Path.join(System.tmp_dir!(), "minions-stale-pr-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    root = Paths.canonical!(root)
    repo_path = Path.join(root, "checkout")
    File.mkdir_p!(repo_path)
    Command.git!(repo_path, ["init", "-b", "TEST-44"])

    Command.git!(repo_path, [
      "remote",
      "add",
      "origin",
      "https://github.com/example/webapp.git"
    ])

    Store.create(Minions.Workflow.ScanRoot, %{path: root})
    checkout = Store.get(Checkout, ctx.reservation.checkout_id)
    Store.update(checkout, %{path: repo_path})

    pr =
      Store.create(Minions.Workflow.PullRequest, %{
        work_item_id: ctx.item.id,
        number: 1,
        url: "https://github.com/example/webapp/pull/1",
        state: "OPEN",
        head: "OLD-1",
        head_sha: "abc"
      })

    github_head = fn head ->
      # The checkout's checkout sync lists PR 1 only under its current branch.
      Application.put_env(:minions, :checkout_pr_lookup, fn _, branch ->
        if branch == head,
          do: [
            %{
              "number" => 1,
              "url" => "https://github.com/example/webapp/pull/1",
              "title" => "Review",
              "state" => "OPEN",
              "isDraft" => false
            }
          ],
          else: []
      end)

      Application.put_env(:minions, :github_command, fn
        "gh", ["pr", "list", "--repo", _, "--head", branch | _], _opts ->
          listed =
            if branch == head,
              do: [
                %{
                  "number" => 1,
                  "title" => "Review",
                  "state" => "OPEN",
                  "url" => "https://github.com/example/webapp/pull/1",
                  "isDraft" => false,
                  "updatedAt" => "2026-11-01T00:00:00Z"
                }
              ],
              else: []

          {Jason.encode!(listed), 0}

        "gh", _args, _opts ->
          {Jason.encode!(%{
             "number" => 1,
             "url" => "https://github.com/example/webapp/pull/1",
             "title" => "Review",
             "state" => "OPEN",
             "isDraft" => false,
             "headRefName" => head,
             "headRefOid" => "def",
             "reviews" => [],
             "comments" => []
           }), 0}
      end)
    end

    on_exit(fn ->
      Application.delete_env(:minions, :github_command)
      Application.delete_env(:minions, :checkout_pr_lookup)
    end)

    preview = %{
      "harness" => "codex",
      "key" => "bot_review",
      "work_item_id" => ctx.item.id,
      "values" => %{"reviewers" => ["alice-dev"], "channel" => "#code-reviews"}
    }

    # GitHub still reports the old branch. The checkout is on the ticket's own
    # branch, which has no PR, so the work item follows it and drops the old PR.
    github_head.("OLD-1")

    assert {:error, %{code: "pr_required"}} =
             Actions.run("preview_skill", preview, ctx.owner)

    refute Store.find(Minions.Workflow.PullRequest, id: pr.id)

    # Once GitHub reports the PR on the checkout's branch, the next sync links it.
    github_head.("TEST-44")
    Minions.Integrations.GitHub.sync()
    assert {:ok, %{invocation: _}} = Actions.run("preview_skill", preview, ctx.owner)

    assert %{number: 1, head: "TEST-44"} =
             Store.find(Minions.Workflow.PullRequest, work_item_id: ctx.item.id)
  end

  @tag skip: is_nil(System.find_executable("tmux"))
  test "launch snapshots the Bot review profile, resolves Alice, and reconnects without a second run",
       ctx do
    alias Minions.Agents.Runtime
    {:ok, _} = Minions.Workflow.PromptSettings.save("Run approved gh commands directly.")

    alias Minions.LocalGit.{Command, Paths}
    root = Path.join(System.tmp_dir!(), "minions-action-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    root = Paths.canonical!(root)
    repo_path = Path.join(root, "checkout")
    File.mkdir_p!(repo_path)
    Command.git!(repo_path, ["init", "-b", "TEST-44"])

    Command.git!(repo_path, [
      "remote",
      "add",
      "origin",
      "https://github.com/example/webapp.git"
    ])

    Minions.Workflow.Store.create(Minions.Workflow.ScanRoot, %{path: root})
    checkout = Store.get(Checkout, ctx.reservation.checkout_id)
    Store.update(checkout, %{path: repo_path, pr_number: 1})

    # The reserved work item's linked PR is the one its skills see.
    item_pr =
      Store.create(Minions.Workflow.PullRequest, %{
        work_item_id: ctx.item.id,
        number: 1,
        url: "https://github.com/example/webapp/pull/1",
        state: "OPEN",
        head: "TEST-44",
        head_sha: "abc"
      })

    Store.update(ctx.session, %{closed_at: Store.now()})
    binary = Path.join(root, "fake-codex")

    # Records each launch and submitted line beside itself (see records/2).
    File.write!(binary, ~S"""
    #!/usr/bin/env elixir
    defmodule FakeCodex do
      @dir Path.dirname(__ENV__.file)

      def start do
        record("launches.log", :erlang.term_to_binary(%{argv: System.argv(), cwd: File.cwd!()}))
        :ok = :shell.start_interactive({:noshell, :raw})
        # Raw bytes: a paste can split a UTF-8 character across reads.
        :ok = :io.setopts(:standard_io, encoding: :latin1)
        IO.binwrite("\e[?2004h")
        banner()
        loop("")
      end

      defp loop(pending) do
        case IO.binread(:stdio, 65_536) do
          data when is_binary(data) ->
            [rest | lines] = (pending <> data) |> String.split(~r/[\r\n]/) |> Enum.reverse()
            lines |> Enum.reverse() |> Enum.each(&handle/1)
            loop(rest)

          _ ->
            :ok
        end
      end

      defp handle(line) do
        command =
          line
          |> String.trim()
          |> String.replace_prefix("\e[200~", "")
          |> String.replace_suffix("\e[201~", "")

        record("commands.log", command)

        cond do
          command == "/clear" ->
            banner()

          String.starts_with?(command, "/model ") ->
            [_, model | _] = String.split(command)
            [_, effort] = String.split(command, "--reasoning=")
            say("Model changed to #{model} #{effort} for this session only")

          String.starts_with?(command, "$my-skills:") ->
            say("SKILL_INVOKED:" <> command)

          true ->
            say(command)
        end
      end

      defp banner, do: say("OpenAI Codex (test)\r\nAsk Codex to do anything")
      defp say(text), do: IO.binwrite(text <> "\r\n")

      defp record(name, data),
        do: File.write!(Path.join(@dir, name), Base.encode64(data) <> "\n", [:append])
    end

    FakeCodex.start()
    """)

    File.chmod!(binary, 0o700)
    Application.put_env(:minions, :agent_executables, %{"codex" => binary})

    on_exit(fn ->
      Application.delete_env(:minions, :agent_executables)
      File.rm_rf!(root)
    end)

    Minions.Agents.Profiles.save!(
      Minions.Agents.Harnesses.get!("codex"),
      "review_check",
      "light-model",
      "low"
    )

    Minions.Agents.Profiles.save!(
      Minions.Agents.Harnesses.get!("codex"),
      "bot_review",
      "strong-model",
      "high"
    )

    args = %{
      "harness" => "codex",
      "key" => "bot_review",
      "work_item_id" => ctx.item.id,
      "values" => %{"reviewers" => ["alice-dev"], "channel" => "#code-reviews"},
      "additional_prompt" => String.duplicate("Focus on café 🚀.\nKeep existing work.\n", 200)
    }

    assert {:ok, run} = Actions.run("start_skill", args, ctx.owner)
    session = Store.get(Session, run.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)
    assert run.status == "starting"
    await_preparation(session, run.id)

    initial_commands =
      commands(root)

    assert [skill_command] = initial_commands
    assert String.starts_with?(skill_command, "$my-skills:bot-review ")
    assert skill_command =~ Runtime.plain_prompt()
    assert skill_command == Runtime.invocation(Store.get(ActionRun, run.id))
    assert run.inputs["additional_prompt"] == String.trim(args["additional_prompt"])
    assert run.model == "strong-model"
    assert run.effort == "high"
    assert run.inputs["values"]["channel"] == "#code-reviews"
    assert run.inputs["values"]["reviewers"] == ["alice-dev"]
    assert run.inputs["label"] == "Reviews & feedback"

    assert {:ok, %{session_id: id}} =
             Actions.run("attach", %{"session_id" => session.id}, ctx.owner)

    assert id == session.id

    {:ok, socket} =
      connect(
        MinionsWeb.AgentSocket,
        %{"token" => elem(Actions.run("attach", %{"session_id" => id}, ctx.owner), 1).token},
        connect_info: %{peer_data: %{address: {127, 0, 0, 1}}}
      )

    assert {:error, _} = subscribe_and_join(socket, "agent:" <> Ash.UUID.generate(), %{})
    assert {:ok, _, socket} = subscribe_and_join(socket, "agent:" <> id, %{})
    send(socket.channel_pid, {:terminal_output, Base.encode64("regression output")})
    send(socket.channel_pid, {:terminal_control, socket.channel_pid})
    assert_push "output", %{data: "cmVncmVzc2lvbiBvdXRwdXQ="}
    assert_push "control", %{mine: true}
    # A second output push must still have a socket as channel state.
    send(socket.channel_pid, {:terminal_output, Base.encode64("second output")})
    assert_push "output", %{data: "c2Vjb25kIG91dHB1dA=="}
    control_ref = push(socket, "control", %{})
    assert_reply control_ref, :ok
    input_ref = push(socket, "input", %{"data" => "hello\r"})
    assert_reply input_ref, :ok
    release_ref = push(socket, "release_control", %{})
    assert_reply release_ref, :ok
    assert_push "control", %{mine: false, controlled: false}
    blocked_input = push(socket, "input", %{"data" => "should-not-type\r"})
    assert_reply blocked_input, :error, %{message: "Take control before typing."}
    assert Runtime.alive?(session.tmux_name)
    regain_ref = push(socket, "control", %{})
    assert_reply regain_ref, :ok
    Process.unlink(socket.channel_pid)
    terminal_ref = Process.monitor(socket.assigns.terminal)
    close(socket)
    assert_receive {:DOWN, ^terminal_ref, :process, _, :normal}
    assert Runtime.alive?(session.tmux_name)
    assert length(Store.all(ActionRun)) == 2

    assert {:ok, %{status: "resetting"}} = Actions.run("retry", %{"session_id" => id}, ctx.owner)

    assert {:error, %{code: "agent_busy"}} =
             Actions.run("retry", %{"session_id" => id}, ctx.owner)

    await_preparation(session, run.id)

    retry_commands =
      commands(root)
      |> Enum.take(-3)

    assert ["/clear", "/model strong-model --reasoning=high", ^skill_command] =
             retry_commands

    assert Store.get(ActionRun, run.id).status == "running"
    assert Store.get(ActionRun, run.id).model == "strong-model"

    assert {:ok, %{closed: true, status: "stopped"}} =
             Actions.run("stop", %{"session_id" => session.id}, ctx.owner)

    for values <- [
          %{"reviewers" => []},
          %{"reviewers" => ["unknown"]},
          %{"reviewers" => ["alice-dev"], "reviews_are_in" => "yes"},
          %{"reviewers" => ["alice-dev"], "channel" => "no-hash"}
        ] do
      assert {:error, %{code: "invalid_field"}} =
               Actions.run("start_skill", Map.put(args, "values", values), ctx.owner)
    end

    # A hidden field's stale value is ignored.
    assert {:ok, reviews_in} =
             Actions.run(
               "start_skill",
               %{
                 "harness" => "codex",
                 "key" => "bot_review",
                 "work_item_id" => ctx.item.id,
                 "values" => %{
                   "reviews_are_in" => true,
                   "reviewers" => ["unknown-stale-selection"],
                   "channel" => "#code-reviews"
                 }
               },
               ctx.owner
             )

    reviews_in_session = Store.get(Session, reviews_in.session_id)
    on_exit(fn -> Runtime.stop(reviews_in_session.tmux_name) end)
    await_preparation(reviews_in_session, reviews_in.id)
    assert reviews_in.inputs["values"]["reviews_are_in"] == true
    assert is_nil(reviews_in.inputs["values"]["reviewers"])

    [reviews_in_invocation] = Enum.take(commands(root), -1)

    assert "$my-skills:bot-review Reviews are in " <> rest = reviews_in_invocation
    encoded = String.replace_suffix(rest, " " <> Runtime.plain_prompt(), "")

    assert Jason.decode!(encoded) == %{
             "pr_url" => "https://github.com/example/webapp/pull/1",
             "channel" => "#code-reviews"
           }

    assert Runtime.invocation(Store.get(ActionRun, reviews_in.id)) == reviews_in_invocation

    assert {:ok, %{closed: true}} =
             Actions.run("stop", %{"session_id" => reviews_in.session_id}, ctx.owner)

    # Until the PR sync links the ticket's PR, the checkout's scanned PR stands in.
    Ash.destroy!(item_pr)

    assert {:ok,
            %{
              context: %{
                "pr.url" => "https://github.com/example/webapp/pull/1",
                "pr.branch" => "TEST-44"
              }
            }} =
             Actions.run(
               "skill_details",
               %{"harness" => "codex", "key" => "bot_review", "work_item_id" => ctx.item.id},
               ctx.owner
             )

    # Implementation needs a reserved Linear ticket, not a PR or review recipients.
    Store.update(Store.get(Checkout, checkout.id), %{pr_number: nil, pr_url: nil})

    assert {:ok, implementation} =
             Actions.run(
               "start_skill",
               %{
                 "harness" => "codex",
                 "key" => "implement",
                 "work_item_id" => ctx.item.id,
                 "linear_id" => "OTHER-999",
                 "yolo" => true,
                 "model" => "override-model",
                 "effort" => "xhigh",
                 "additional_prompt" => "Add coverage for the edge case."
               },
               ctx.owner
             )

    implementation_session = Store.get(Session, implementation.session_id)
    on_exit(fn -> Runtime.stop(implementation_session.tmux_name) end)
    await_preparation(implementation_session, implementation.id)

    implementation_commands =
      commands(root)
      |> Enum.take(-1)

    assert [implementation_prompt] = implementation_commands
    assert implementation.skill == "my-skills:implement"

    # A model or effort changed at launch is saved as the skill's setting.
    assert %{model: "override-model", effort: "xhigh"} =
             Store.find(Minions.Workflow.AgentSettings,
               harness_id: Minions.Agents.Harnesses.get!("codex").id,
               profile: "implement"
             )

    assert implementation.yolo

    assert implementation_prompt ==
             Minions.Agents.LaunchOptions.append_prompt(
               "$my-skills:implement TEST-44 " <> Runtime.plain_prompt(),
               "Add coverage for the edge case."
             )

    assert implementation.model == "override-model"
    assert implementation.effort == "xhigh"
    assert implementation.inputs["arguments"] == "TEST-44"
    assert implementation.inputs["context"] == %{"ticket.identifier" => "TEST-44"}
    assert is_nil(implementation.inputs["pr_url"])

    launch = last_launch(root)
    assert ["--model", "override-model"] in Enum.chunk_every(launch.argv, 2, 1, :discard)
    assert ~s(model_reasoning_effort="xhigh") in launch.argv
    assert "--dangerously-bypass-approvals-and-sandbox" in launch.argv
    refute "--sandbox" in launch.argv
    refute "--ask-for-approval" in launch.argv
    refute implementation_prompt in launch.argv
    assert launch.cwd == repo_path

    assert {:error, %{code: "forbidden"}} =
             Actions.run("attach", %{"session_id" => implementation.session_id}, ctx.other)

    assert {:ok, %{closed: true}} =
             Actions.run("stop", %{"session_id" => implementation.session_id}, ctx.owner)

    # A plain launch uses the shared guidance without a PR or a skill.
    Minions.Agents.Profiles.save!(
      Minions.Agents.Harnesses.get!("codex"),
      "plain",
      "plain-model",
      "medium"
    )

    assert {:ok, details} = Actions.run("harness_details", %{"harness" => "codex"}, ctx.owner)
    assert details.prompt == Runtime.plain_prompt()
    before_plain = length(commands(root))

    assert {:ok, plain_run} =
             Actions.run(
               "start_harness",
               %{
                 "harness" => "codex",
                 "work_item_id" => ctx.item.id,
                 "additional_prompt" => "Inspect the tests."
               },
               ctx.owner
             )

    plain_session = Store.get(Session, plain_run.session_id)
    on_exit(fn -> Runtime.stop(plain_session.tmux_name) end)
    await_preparation(plain_session, plain_run.id)

    plain_commands =
      commands(root) |> Enum.drop(before_plain)

    plain_prompt =
      Minions.Agents.LaunchOptions.append_prompt(details.prompt, "Inspect the tests.")

    assert [^plain_prompt] = plain_commands

    plain_launch = last_launch(root)
    assert ["--model", "plain-model"] in Enum.chunk_every(plain_launch.argv, 2, 1, :discard)
    assert ~s(model_reasoning_effort="medium") in plain_launch.argv

    assert plain_run.skill == "plain"
    refute plain_run.yolo
    refute Map.has_key?(plain_run.inputs, "pr_url")
    refute Map.has_key?(plain_run.inputs, "reviewers")
    refute Runtime.invocation(Store.get(ActionRun, plain_run.id)) =~ "$my-skills:"

    assert {:ok, _} =
             Actions.run(
               "retry",
               %{"session_id" => plain_session.id, "additional_prompt" => ""},
               ctx.owner
             )

    await_preparation(plain_session, plain_run.id)

    retry_plain_commands =
      commands(root)
      |> Enum.take(-3)

    assert [
             "/clear",
             "/model plain-model --reasoning=medium",
             retry_plain_prompt
           ] = retry_plain_commands

    assert retry_plain_prompt == details.prompt

    assert Store.get(ActionRun, plain_run.id).inputs["additional_prompt"] == ""

    assert {:ok, _} = Actions.run("stop", %{"session_id" => plain_session.id}, ctx.owner)

    assert {:ok, _} =
             Minions.Workflow.Actions.run(
               :release_checkout,
               %{work_item_id: ctx.item.id},
               ctx.owner
             )

    plain_path = Path.join(root, "plain notes")
    File.mkdir!(plain_path)
    File.write!(Path.join(plain_path, "notes.txt"), "Existing notes")
    plain_checkout = Minions.LocalGit.WorkspaceCheckouts.add(plain_path)
    reservation_count = length(Store.all(Reservation))
    item_count = length(Store.all(WorkItem))

    for target <- [Store.get(Checkout, checkout.id), plain_checkout] do
      params = %{
        "harness" => "codex",
        "checkout_id" => target.id,
        "additional_prompt" => "Inspect this checkout."
      }

      assert {:error, %{code: "unauthorized"}} = Actions.run("start_harness", params, nil)
      assert {:ok, independent} = Actions.run("start_harness", params, ctx.owner)
      assert independent.checkout_id == target.id
      assert is_nil(independent.reservation_id)
      assert is_nil(independent.work_item_id)
      assert is_nil(independent.ticket)

      independent_session = Store.get(Session, independent.session_id)
      on_exit(fn -> Runtime.stop(independent_session.tmux_name) end)
      await_preparation(independent_session, independent.id)
      assert Minions.Agents.CheckoutSessions.open_agent?(target.id)
      assert Minions.Agents.CheckoutSessions.open_count(target.id) == 1

      assert last_launch(root).cwd == target.path

      assert {:ok, %{token: token}} =
               Actions.run("attach", %{"session_id" => independent_session.id}, ctx.owner)

      assert is_binary(token)

      assert {:error, %{code: "forbidden"}} =
               Actions.run("attach", %{"session_id" => independent_session.id}, ctx.other)

      assert {:ok, %{occupied_checkouts: occupied}} = Actions.run("list", %{}, ctx.other)
      assert target.id in occupied
      assert {:ok, %{runs: own_runs}} = Actions.run("workspace_sessions", %{}, ctx.owner)
      assert Enum.any?(own_runs, &(&1.id == independent.id && &1.checkout_id == target.id))

      Minions.Agents.TerminalUsage.record(independent_session, Store.now())
      assert Store.get(Checkout, target.id).last_terminal_used_at

      assert {:ok, _} = Actions.run("retry", %{"session_id" => independent_session.id}, ctx.owner)
      await_preparation(independent_session, independent.id)
      assert {:ok, _} = Actions.run("stop", %{"session_id" => independent_session.id}, ctx.owner)
      refute Minions.Agents.CheckoutSessions.open_agent?(target.id)

      assert {:error, %{code: "session_closed"}} =
               Actions.run("attach", %{"session_id" => independent_session.id}, ctx.owner)

      # Resume starts from the conversation's own settings; the operator's choices win.
      if target.id == plain_checkout.id do
        conversation = Ash.UUID.generate()
        stopped = Store.get(ActionRun, independent.id)
        launches = length(records(root, "launches.log"))

        Store.update(stopped, %{
          model: "original-model",
          effort: "high",
          inputs: Map.put(stopped.inputs, "resume_conversation_id", conversation)
        })

        assert {:ok, resumed} =
                 Actions.run(
                   "resume_conversation",
                   %{"session_id" => independent_session.id, "effort" => "low", "yolo" => true},
                   ctx.owner
                 )

        resumed_session = Store.get(Session, resumed.session_id)
        on_exit(fn -> Runtime.stop(resumed_session.tmux_name) end)
        assert resumed.session_id != independent_session.id
        assert %{model: "original-model", effort: "low", yolo: true} = resumed
        assert resumed.inputs["resume_conversation_id"] == conversation
        await_launch(root, launches, System.monotonic_time(:millisecond) + 5_000)
        argv = last_launch(root).argv
        assert ["resume" | _] = argv
        assert List.last(argv) == conversation

        assert "--dangerously-bypass-approvals-and-sandbox" in argv

        assert ["--model", "original-model", "-c", ~s(model_reasoning_effort="low")] ==
                 argv |> Enum.drop_while(&(&1 != "--model")) |> Enum.take(4)

        assert {:ok, _} = Actions.run("stop", %{"session_id" => resumed.session_id}, ctx.owner)
      end
    end

    # Skill actions also run on an unreserved checkout, without a ticket.
    unreserved = %{"checkout_id" => checkout.id, "harness" => "codex"}

    reviews_in_values = %{"reviews_are_in" => true, "channel" => "#code-reviews"}

    assert {:ok, %{context: %{"ticket.identifier" => nil}, defaults: %{}}} =
             Actions.run("skill_details", Map.put(unreserved, "key", "implement"), ctx.owner)

    assert {:error, %{code: "pr_required"}} =
             Actions.run(
               "start_skill",
               Map.merge(unreserved, %{
                 "harness" => "codex",
                 "key" => "bot_review",
                 "values" => reviews_in_values
               }),
               ctx.owner
             )

    Store.update(Store.get(Checkout, checkout.id), %{pr_number: 7})

    for {params, expected} <- [
          {%{"harness" => "codex", "key" => "implement"}, "$my-skills:implement"},
          {%{"harness" => "codex", "key" => "bot_review", "values" => reviews_in_values},
           ~s($my-skills:bot-review Reviews are in {"channel":"#code-reviews","pr_url":"https://github.com/example/webapp/pull/7"})},
          {%{"harness" => "codex", "key" => "branch_task"}, ~s(branch="TEST-44")}
        ] do
      assert {:ok, ticketless} =
               Actions.run("start_skill", Map.merge(unreserved, params), ctx.owner)

      assert is_nil(ticketless.work_item_id)
      assert is_nil(ticketless.reservation_id)

      ticketless_session = Store.get(Session, ticketless.session_id)
      on_exit(fn -> Runtime.stop(ticketless_session.tmux_name) end)
      await_preparation(ticketless_session, ticketless.id)

      assert Runtime.invocation(Store.get(ActionRun, ticketless.id))
             |> String.replace_suffix(" " <> Runtime.plain_prompt(), "")
             |> String.ends_with?(expected)

      assert {:ok, _} = Actions.run("retry", %{"session_id" => ticketless_session.id}, ctx.owner)
      await_preparation(ticketless_session, ticketless.id)

      assert {:ok, %{closed: true}} =
               Actions.run("stop", %{"session_id" => ticketless_session.id}, ctx.owner)
    end

    # A retry fails once a value the skill's arguments were built from has changed.
    assert {:ok, rc} =
             Actions.run("start_skill", Map.put(unreserved, "key", "branch_task"), ctx.owner)

    rc_session = Store.get(Session, rc.session_id)
    on_exit(fn -> Runtime.stop(rc_session.tmux_name) end)
    await_preparation(rc_session, rc.id)
    Command.git!(repo_path, ["checkout", "-q", "-b", "TEST-45"])

    assert {:error, %{code: "target_changed"}} =
             Actions.run("retry", %{"session_id" => rc_session.id}, ctx.owner)

    assert {:ok, _} = Actions.run("stop", %{"session_id" => rc_session.id}, ctx.owner)
    Command.git!(repo_path, ["checkout", "-q", "-b", "main"])

    assert {:error, %{code: "invalid_branch"}} =
             Actions.run("start_skill", Map.put(unreserved, "key", "branch_task"), ctx.owner)

    Minions.Agents.SkillDefinition
    |> Store.find(key: "implement")
    |> Store.update(%{enabled: false})

    assert {:error, %{code: "skill_disabled"}} =
             Actions.run("start_skill", Map.put(unreserved, "key", "implement"), ctx.owner)

    assert {:error, %{code: "unknown_skill"}} =
             Actions.run("start_skill", Map.put(unreserved, "key", "missing"), ctx.owner)

    assert length(Store.all(Reservation)) == reservation_count
    assert length(Store.all(WorkItem)) == item_count
    assert File.read!(Path.join(plain_path, "notes.txt")) == "Existing notes"
    refute File.exists?(Path.join(plain_path, ".git"))
  end

  defp await_preparation(session, run_id, expected_status \\ "running") do
    {:ok, terminal} = Minions.Agents.Terminal.ensure(session)
    terminal_ref = Process.monitor(terminal)
    supervisor = start_supervised!({Task.Supervisor, []}, id: Ash.UUID.generate())

    task =
      Task.Supervisor.async_nolink(supervisor, fn ->
        Minions.Agents.Terminal.subscribe(terminal)

        if Store.get(ActionRun, run_id).status in ["starting", "resetting"] do
          receive do
            {:terminal_automation, false, false} -> :ok
          after
            15_000 -> flunk("Action preparation did not finish")
          end
        end

        Store.get(ActionRun, run_id).status
      end)

    assert Task.await(task, 20_000) == expected_status
    assert_receive {:DOWN, ^terminal_ref, :process, _, :normal}

    if expected_status == "running" do
      root = Path.dirname(Application.fetch_env!(:minions, :agent_executables)["codex"])
      invocation = Minions.Agents.Runtime.invocation(Store.get(ActionRun, run_id))
      await_command(root, invocation, System.monotonic_time(:millisecond) + 5000)
    end
  end

  # Preparation ends once Enter is sent; the fake records the line after reading it.
  # There is no message to await from that OS process, so poll its log briefly.
  defp await_launch(root, launched, deadline) do
    cond do
      length(records(root, "launches.log")) > launched ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("The fake Codex was not launched again")

      true ->
        Process.sleep(20)
        await_launch(root, launched, deadline)
    end
  end

  defp await_command(root, command, deadline) do
    cond do
      List.last(commands(root)) == command ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("The fake Codex did not receive the invocation")

      true ->
        Process.sleep(20)
        await_command(root, command, deadline)
    end
  end

  defp commands(root), do: records(root, "commands.log")

  defp last_launch(root),
    do: root |> records("launches.log") |> List.last() |> :erlang.binary_to_term()

  # Base64 lines written by the fake Codex; empty commands are kept.
  defp records(root, name) do
    case File.read(Path.join(root, name)) do
      {:ok, content} ->
        content |> String.split("\n") |> Enum.drop(-1) |> Enum.map(&Base.decode64!/1)

      {:error, :enoent} ->
        []
    end
  end

  defp first_run({:ok, %{runs: [run | _]}}), do: {:ok, run}
end
