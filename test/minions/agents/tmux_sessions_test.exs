defmodule Minions.Agents.TmuxSessionsTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{Actions, TmuxSessions}

  setup do
    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "tmux-owner@example.test"})
    Application.put_env(:minions, :tmux_socket_paths, ["/tmp/test-default", "/tmp/test-minions"])

    on_exit(fn ->
      Application.delete_env(:minions, :tmux_socket_paths)
      Application.delete_env(:minions, :tmux_command)
      Application.delete_env(:minions, :tmux_socket_roots)
    end)

    %{owner: owner}
  end

  test "lists sessions across servers, grouping their panes and preserving paths" do
    Application.put_env(:minions, :tmux_command, fn "tmux", args, _ ->
      case args do
        ["-S", "/tmp/test-default", "list-panes" | _] ->
          {"$0\twork\t123\t1\t1700000000\t0\tcodex\t/tmp/my project\n$0\twork\t123\t1\t1700000000\t0\tzsh\t/tmp/other",
           0}

        ["-S", "/tmp/test-minions", "list-panes" | _] ->
          {"$0\told\t456\t0\t1700000000\t1\tpython\t/tmp/ended", 0}
      end
    end)

    %{sessions: sessions} = TmuxSessions.list()
    assert length(sessions) == 2
    work = Enum.find(sessions, &(&1.name == "work"))
    assert work.panes == 2
    assert work.directory == "/tmp/my project, /tmp/other"
    assert work.attached
    assert work.status == "Running"
    assert work.last_activity_at == "2023-11-14T22:13:20Z"
    assert Enum.find(sessions, &(&1.name == "old")).status == "Ended"
  end

  test "discovers all users' socket directories instead of filtering by the current uid" do
    root = Path.join(System.tmp_dir!(), "tmux-discovery-#{Ash.UUID.generate()}")

    for uid <- [1001, 1002] do
      File.mkdir_p!(Path.join(root, "tmux-#{uid}"))
      File.write!(Path.join([root, "tmux-#{uid}", "default"]), "test socket")
    end

    on_exit(fn -> File.rm_rf!(root) end)
    Application.delete_env(:minions, :tmux_socket_paths)
    Application.put_env(:minions, :tmux_socket_roots, [root])

    Application.put_env(:minions, :tmux_command, fn
      "id", ["-nu", _], _ ->
        {"socket-owner", 0}

      "tmux", ["-S", socket, "list-panes" | _], _ ->
        if String.starts_with?(socket, root),
          do: {"$0\twork\t123\t0\t1700000000\t0\tzsh\t/tmp/work", 0},
          else: {"", 1}
    end)

    %{sessions: sessions, unavailable_servers: []} = TmuxSessions.list()
    assert length(sessions) == 2
    assert Enum.any?(sessions, &String.contains?(&1.socket, "tmux-1001"))
    assert Enum.any?(sessions, &String.contains?(&1.socket, "tmux-1002"))
    assert Enum.all?(sessions, &(&1.os_user == "socket-owner"))
  end

  test "protected servers are reported rather than silently omitted" do
    Application.put_env(:minions, :tmux_command, fn "tmux", args, _ ->
      case args do
        ["-S", "/tmp/test-default", "list-panes" | _] ->
          {"$0\twork\t123\t0\t1700000000\t0\tzsh\t/tmp/work", 0}

        ["-S", "/tmp/test-minions", "list-panes" | _] ->
          {"error connecting: Permission denied", 1}
      end
    end)

    %{sessions: [session], unavailable_servers: [blocked]} = TmuxSessions.list()
    assert session.name == "work"
    assert blocked.socket == "/tmp/test-minions"
    assert blocked.error =~ "Administrator access"
  end

  test "a missing tmux server closes stale records as interrupted, not stopped", %{owner: owner} do
    alias Minions.Agents.{ActionRun, Session}
    alias Minions.Workflow.{Store, WorkingDirectory}

    dir = Store.create(WorkingDirectory, %{kind: "directory", path: "/tmp/tmux-cleanup"})

    session =
      Store.create(Session, %{
        directory_id: dir.id,
        owner_id: owner.id,
        tmux_name: "agent-#{Ash.UUID.generate()}"
      })

    run =
      Store.create(ActionRun, %{
        session_id: session.id,
        skill: "plain",
        agent: "codex",
        status: "running",
        model: "test",
        effort: "medium",
        inputs: %{}
      })

    Minions.Repo.query!(
      "UPDATE agent_sessions SET inserted_at = now() - interval '2 minutes' WHERE id = $1",
      [Ecto.UUID.dump!(session.id)]
    )

    Application.put_env(:minions, :tmux_command, fn "tmux",
                                                    ["-L", socket, "list-sessions" | _],
                                                    _ ->
      {"no server running on #{socket}", 1}
    end)

    assert %{closed: 1} = TmuxSessions.close_stale()
    assert Store.get(Session, session.id).closed_at
    assert Store.get(ActionRun, run.id).status == "interrupted"
  end

  test "stop targets the signed session, while forged and replaced sessions are rejected", %{
    owner: owner
  } do
    test_pid = self()

    Application.put_env(:minions, :tmux_command, fn "tmux", args, _ ->
      case args do
        ["-S", "/tmp/test-default", "list-panes" | _] ->
          {"$0\twork\t123\t0\t1700000000\t0\tzsh\t/tmp/work", 0}

        ["-S", "/tmp/test-minions", "list-panes" | _] ->
          {"", 1}

        ["-S", socket, "kill-session", "-t", id] ->
          send(test_pid, {:stopped, socket, id})
          {"", 0}
      end
    end)

    [session] = TmuxSessions.list().sessions

    assert {:error, %{code: "invalid_session"}} =
             Actions.run("stop_tmux_session", %{"token" => "forged"}, owner)

    refute_received {:stopped, _, _}

    assert {:ok, %{stopped: true}} =
             Actions.run("stop_tmux_session", %{"token" => session.token}, owner)

    assert_received {:stopped, "/tmp/test-default", "$0"}

    stale =
      Phoenix.Token.sign(
        MinionsWeb.Endpoint,
        "tmux-stop",
        {"/tmp/test-default", "$0", "old-created-time"}
      )

    assert {:error, %{code: "invalid_session"}} =
             Actions.run("stop_tmux_session", %{"token" => stale}, owner)

    refute_received {:stopped, _, _}
    assert {:error, %{code: "unauthorized"}} = Actions.run("list_tmux_sessions", %{}, nil)
  end
end
