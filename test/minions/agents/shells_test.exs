defmodule Minions.Agents.ShellsTest do
  use Minions.DataCase, async: false
  import Phoenix.ChannelTest
  @endpoint MinionsWeb.Endpoint
  alias Minions.Agents.{Actions, Runtime, ShellSession, Terminal}
  alias Minions.Workflow.{Repository, Store, TmuxSettings, WorkingDirectory}
  alias Minions.LocalGit.{Command, Paths}

  setup do
    previous_shell = System.get_env("SHELL")
    System.put_env("SHELL", "/bin/sh")

    on_exit(fn ->
      if previous_shell,
        do: System.put_env("SHELL", previous_shell),
        else: System.delete_env("SHELL")
    end)

    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "shell-owner@example.test"})
    other = Ash.Seed.seed!(Minions.Accounts.User, %{email: "shell-other@example.test"})
    root = Path.join(System.tmp_dir!(), "minions-shell-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    root = Paths.canonical!(root)
    checkout = Path.join(root, "a checkout's directory")
    File.mkdir_p!(checkout)
    Command.git!(checkout, ["init", "-b", "main"])
    Command.git!(checkout, ["remote", "add", "origin", "https://github.com/example/shells.git"])
    Store.create(Minions.Workflow.ScanRoot, %{path: root})

    repository =
      Store.create(Repository, %{
        name: "example/shells",
        remote: "https://github.com/example/shells.git"
      })

    directory =
      Store.create(WorkingDirectory, %{
        path: checkout,
        kind: "clone",
        repository_id: repository.id
      })

    on_exit(fn -> File.rm_rf!(root) end)
    %{owner: owner, other: other, directory: directory}
  end

  test "listing, attachment and stop are owner scoped and closed terminals cannot reconnect",
       ctx do
    session =
      Store.create(ShellSession, %{
        name: "Tests",
        tmux_name: "shell-#{Ash.UUID.generate()}",
        directory_id: ctx.directory.id,
        owner_id: ctx.owner.id
      })

    assert {:ok, %{terminals: []}} =
             Actions.run("list_terminals", %{"directory_id" => ctx.directory.id}, ctx.other)

    assert {:ok, %{terminals: [%{name: "Tests"}]}} =
             Actions.run("list_terminals", %{"directory_id" => ctx.directory.id}, ctx.owner)

    assert {:error, %{code: "unauthorized"}} = Actions.run("open_terminal", %{}, nil)

    for operation <- ["attach_terminal", "stop_terminal"] do
      assert {:error, %{code: "forbidden"}} =
               Actions.run(operation, %{"session_id" => session.id}, ctx.other)
    end

    assert {:ok, %{token: token}} =
             Actions.run("attach_terminal", %{"session_id" => session.id}, ctx.owner)

    local = %{peer_data: %{address: {127, 0, 0, 1}}}

    assert {:ok, _} =
             MinionsWeb.AgentSocket.connect(%{"token" => token}, %Phoenix.Socket{}, local)

    assert :error =
             MinionsWeb.AgentSocket.connect(%{"token" => token <> "x"}, %Phoenix.Socket{}, local)

    assert :error =
             MinionsWeb.AgentSocket.connect(%{"token" => token}, %Phoenix.Socket{}, %{
               peer_data: %{address: {10, 0, 0, 1}}
             })

    Store.update(session, %{closed_at: Store.now()})
    assert :error = MinionsWeb.AgentSocket.connect(%{"token" => token}, %Phoenix.Socket{}, local)

    assert {:error, %{code: "session_closed"}} =
             Actions.run("attach_terminal", %{"session_id" => session.id}, ctx.owner)
  end

  test "renaming persists a validated name without changing the shell and requires its owner",
       ctx do
    session =
      Store.create(ShellSession, %{
        name: "Tests",
        tmux_name: "shell-#{Ash.UUID.generate()}",
        directory_id: ctx.directory.id,
        owner_id: ctx.owner.id
      })

    params = %{"session_id" => session.id, "kind" => "shell", "name" => " Server "}

    assert {:error, %{code: "unauthorized"}} = Actions.run("update_session", params, nil)
    assert {:error, %{code: "forbidden"}} = Actions.run("update_session", params, ctx.other)
    assert Store.get(ShellSession, session.id).name == "Tests"

    assert {:ok, %{session_id: id, name: "Server"}} =
             Actions.run("update_session", params, ctx.owner)

    assert id == session.id
    renamed = Store.get(ShellSession, id)
    assert renamed.tmux_name == session.tmux_name
    assert is_nil(renamed.closed_at)

    assert {:ok, %{terminals: [%{name: "Server"}]}} =
             Actions.run("list_terminals", %{"directory_id" => ctx.directory.id}, ctx.owner)

    for name <- [nil, "", "   ", String.duplicate("x", 81)] do
      assert {:error, _} =
               Actions.run("update_session", Map.put(params, "name", name), ctx.owner)

      assert Store.get(ShellSession, id).name == "Server"
    end

    Store.update(renamed, %{closed_at: Store.now()})

    assert {:error, %{code: "session_closed"}} =
             Actions.run("update_session", params, ctx.owner)
  end

  test "previewing a session's screen is owner scoped and refuses closed sessions", ctx do
    session =
      Store.create(ShellSession, %{
        name: "Tests",
        tmux_name: "shell-#{Ash.UUID.generate()}",
        directory_id: ctx.directory.id,
        owner_id: ctx.owner.id
      })

    params = %{"session_id" => session.id, "kind" => "shell"}

    assert {:error, %{code: "unauthorized"}} = Actions.run("preview_session", params, nil)
    assert {:error, %{code: "forbidden"}} = Actions.run("preview_session", params, ctx.other)

    # No tmux session runs under this name, so there is no screen to capture.
    assert {:error, %{code: "preview_unavailable"}} =
             Actions.run("preview_session", params, ctx.owner)

    Store.update(session, %{closed_at: Store.now()})

    assert {:error, %{code: "session_closed"}} =
             Actions.run("preview_session", params, ctx.owner)
  end

  test "name suggestions and renaming work through the public action", ctx do
    session =
      Store.create(ShellSession, %{
        name: "Tests",
        tmux_name: "shell-#{Ash.UUID.generate()}",
        directory_id: ctx.directory.id,
        owner_id: ctx.owner.id
      })

    assert {:ok, %{name: name}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :agent_action,
               %{operation: "suggest_terminal_name", params: %{}},
               actor: ctx.owner
             )
             |> Ash.run_action()

    assert name =~ ~r/^[A-Z][a-z]+ [A-Z][a-z]+$/

    assert {:ok, %{name: another_name}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :agent_action,
               %{operation: "suggest_terminal_name", params: %{"exclude_name" => name}},
               actor: ctx.owner
             )
             |> Ash.run_action()

    refute another_name == name

    assert {:ok, %{name: ^name}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :agent_action,
               %{
                 operation: "update_session",
                 params: %{"session_id" => session.id, "kind" => "shell", "name" => name}
               },
               actor: ctx.owner
             )
             |> Ash.run_action()

    assert Store.get(ShellSession, session.id).name == name
  end

  test "terminal names are required, trimmed, and bounded", ctx do
    for name <- [nil, "", "   ", String.duplicate("x", 81)] do
      assert {:error, _} =
               Ash.create(ShellSession, %{
                 name: name,
                 tmux_name: "unused",
                 directory_id: ctx.directory.id,
                 owner_id: ctx.owner.id
               })
    end

    assert {:ok, %{name: "Server"}} =
             Ash.create(ShellSession, %{
               name: " Server ",
               tmux_name: "unused",
               directory_id: ctx.directory.id,
               owner_id: ctx.owner.id
             })
  end

  @tag skip: is_nil(System.find_executable("tmux"))
  test "multiple named shells run independently in the checkout alongside an agent session",
       ctx do
    ticket =
      Store.create(Minions.Workflow.Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "TEST-99",
        title: "Shell test"
      })

    item =
      Store.create(Minions.Workflow.WorkItem, %{
        ticket_id: ticket.id,
        repository_id: ctx.directory.repository_id
      })

    reservation =
      Store.create(Minions.Workflow.Reservation, %{
        directory_id: ctx.directory.id,
        work_item_id: item.id
      })

    agent =
      Store.create(Minions.Agents.Session, %{
        tmux_name: "agent-#{Ash.UUID.generate()}",
        reservation_id: reservation.id,
        owner_id: ctx.owner.id
      })

    Store.create(Minions.Agents.ActionRun, %{
      session_id: agent.id,
      skill: "plain",
      agent: "codex",
      status: "exited",
      model: "test",
      effort: "medium",
      inputs: %{}
    })

    first = open_shell(ctx, "Server")
    second = open_shell(ctx, "Tests")
    refute first.session_id == second.session_id

    assert {:ok, %{terminals: [%{name: "Server"}, %{name: "Tests"}]}} =
             Actions.run("list_terminals", %{"directory_id" => ctx.directory.id}, ctx.owner)

    assert {:ok, %{runs: [%{session_id: agent_id}]}} = Actions.run("list", %{}, ctx.owner)
    assert agent_id == agent.id

    session = Store.get(ShellSession, first.session_id)
    terminal = start_supervised!({Terminal, session}, id: :first_shell)
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert :ok = Terminal.input(terminal, "printf '\\nCWD:%s\\n' \"$PWD\"\r")
    assert_output("CWD:/")
    assert {:ok, history} = Terminal.history(terminal)
    assert history =~ "CWD:#{ctx.directory.path}"

    assert :ok =
             Terminal.input(
               terminal,
               "export MINIONS_SHELL_TEST=first; printf '\\nSET:%s\\n' \"$MINIONS_SHELL_TEST\"\r"
             )

    assert_output("SET:first")

    # Closing the browser attachment leaves the shell running and reconnectable.
    stop_supervised!(:first_shell)
    assert Runtime.alive?(session.tmux_name)
    assert is_nil(Store.get(ShellSession, first.session_id).closed_at)
    terminal = start_supervised!({Terminal, session}, id: :reattached_shell)
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert :ok = Terminal.input(terminal, "printf '\\nSAVED:%s\\n' \"$MINIONS_SHELL_TEST\"\r")
    assert_output("SAVED:first")

    assert {:ok, %{token: token}} =
             Actions.run("attach_terminal", %{"session_id" => second.session_id}, ctx.owner)

    {:ok, socket} =
      connect(MinionsWeb.AgentSocket, %{"token" => token},
        connect_info: %{peer_data: %{address: {127, 0, 0, 1}}}
      )

    assert {:error, _} = subscribe_and_join(socket, "agent:" <> first.session_id, %{})
    assert {:ok, _, socket} = subscribe_and_join(socket, "agent:" <> second.session_id, %{})
    Terminal.subscribe(socket.assigns.terminal)
    control = push(socket, "control", %{})
    assert_reply control, :ok

    input =
      push(socket, "input", %{
        "data" => "printf '\\nOTHER:%s\\n' \"${MINIONS_SHELL_TEST-unset}\"\r"
      })

    assert_reply input, :ok
    assert_output("OTHER:unset")

    # Stopping one shell cannot close the other shell or the Codex session.
    assert {:ok, %{closed: true}} =
             Actions.run("stop_terminal", %{"session_id" => first.session_id}, ctx.owner)

    refute Runtime.alive?(session.tmux_name)
    assert Runtime.alive?(Store.get(ShellSession, second.session_id).tmux_name)
    assert is_nil(Store.get(Minions.Agents.Session, agent.id).closed_at)

    assert {:ok, %{closed: true}} =
             Actions.run("stop_terminal", %{"session_id" => second.session_id}, ctx.owner)

    assert {:ok, %{terminals: []}} =
             Actions.run("list_terminals", %{"directory_id" => ctx.directory.id}, ctx.owner)
  end

  @tag skip: is_nil(System.find_executable("tmux"))
  test "exiting a shell closes its session and notifies the browser without stopping other shells",
       ctx do
    first = open_shell(ctx, "Server")
    second = open_shell(ctx, "Tests")

    assert {:ok, %{token: token}} =
             Actions.run("attach_terminal", %{"session_id" => first.session_id}, ctx.owner)

    {:ok, socket} =
      connect(MinionsWeb.AgentSocket, %{"token" => token},
        connect_info: %{peer_data: %{address: {127, 0, 0, 1}}}
      )

    assert {:ok, _, socket} = subscribe_and_join(socket, "agent:" <> first.session_id, %{})
    control = push(socket, "control", %{})
    assert_reply control, :ok
    input = push(socket, "input", %{"data" => "exit\r"})
    assert_reply input, :ok
    assert_push "ended", %{closed: true}, 5000

    refute is_nil(Store.get(ShellSession, first.session_id).closed_at)

    assert {:ok, %{terminals: [%{session_id: remaining_id}]}} =
             Actions.run("list_terminals", %{"directory_id" => ctx.directory.id}, ctx.owner)

    assert remaining_id == second.session_id
    assert Runtime.alive?(Store.get(ShellSession, second.session_id).tmux_name)

    assert {:error, %{code: "session_closed"}} =
             Actions.run("attach_terminal", %{"session_id" => first.session_id}, ctx.owner)
  end

  @tag skip: is_nil(System.find_executable("tmux"))
  test "blank and omitted names generate distinct saved terminal names", ctx do
    first = open_shell(ctx, "   ")
    params = %{"directory_id" => ctx.directory.id}
    assert {:ok, second} = Actions.run("open_terminal", params, ctx.owner)
    session = Store.get(ShellSession, second.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)

    assert first.name =~ ~r/^[A-Z][a-z]+ [A-Z][a-z]+$/
    assert second.name =~ ~r/^[A-Z][a-z]+ [A-Z][a-z]+$/
    refute first.name == second.name
    assert session.name == second.name
  end

  @tag skip: is_nil(System.find_executable("tmux"))
  test "plain directories can open and attach a terminal", ctx do
    path = Path.join(Path.dirname(ctx.directory.path), "plain folder")
    File.mkdir!(path)
    directory = Minions.LocalGit.WorkspaceDirectories.add(path)
    shell = open_shell(%{ctx | directory: directory}, "Notes")

    assert {:ok, %{token: token}} =
             Actions.run("attach_terminal", %{"session_id" => shell.session_id}, ctx.owner)

    assert is_binary(token)
    refute File.exists?(Path.join(path, ".git"))
  end

  @tag skip: is_nil(System.find_executable("tmux"))
  test "each shell keeps the scrollback limit saved when it opened", ctx do
    history_limit = fn shell ->
      session = Store.get(ShellSession, shell.session_id)

      {output, 0} =
        Command.run(Runtime.executable!("tmux"), [
          "-L",
          Runtime.socket(),
          "display-message",
          "-p",
          "-t",
          session.tmux_name,
          "\#{history_limit}"
        ])

      String.trim(output)
    end

    save_history_limit = &TmuxSettings.save(%{TmuxSettings.current() | history_limit: &1})
    {:ok, _} = save_history_limit.(50_000)
    first = open_shell(ctx, "Large")
    {:ok, _} = save_history_limit.(3_000)
    second = open_shell(ctx, "Small")

    assert history_limit.(first) == "50000"
    assert history_limit.(second) == "3000"
  end

  test "removed and unavailable directories cannot start new shells", ctx do
    Store.update(ctx.directory, %{removed_at: Store.now()})

    assert {:error, %{code: "directory_removed"}} =
             Actions.run(
               "open_terminal",
               %{"directory_id" => ctx.directory.id, "name" => "Server"},
               ctx.owner
             )

    Store.update(Store.get(WorkingDirectory, ctx.directory.id), %{removed_at: nil})
    File.rm_rf!(ctx.directory.path)

    assert {:error, _} =
             Actions.run(
               "open_terminal",
               %{"directory_id" => ctx.directory.id, "name" => "Server"},
               ctx.owner
             )

    assert Store.all(ShellSession) == []
  end

  @tag skip: is_nil(System.find_executable("tmux"))
  test "attachment and accepted input record usage, including the final batched keystroke", ctx do
    shell = open_shell(ctx, "Activity")
    session = Store.get(ShellSession, shell.session_id)
    terminal = start_supervised!({Terminal, session}, id: :activity_shell)
    assert is_nil(Store.get(WorkingDirectory, ctx.directory.id).last_terminal_used_at)

    Terminal.subscribe(terminal)
    attached_at = Store.get(WorkingDirectory, ctx.directory.id).last_terminal_used_at
    assert %DateTime{} = attached_at
    assert {:error, _} = Terminal.input(terminal, "rejected")
    assert Store.get(WorkingDirectory, ctx.directory.id).last_terminal_used_at == attached_at

    assert :ok = Terminal.control(terminal)
    assert :ok = Terminal.input(terminal, "printf activity")
    assert :ok = Terminal.input(terminal, "\r")
    # Stopping the browser bridge must flush the last input before its timer fires.
    stop_supervised!(:activity_shell)
    used_at = Store.get(WorkingDirectory, ctx.directory.id).last_terminal_used_at
    assert DateTime.compare(used_at, attached_at) == :gt
    assert Runtime.alive?(session.tmux_name)
  end

  defp open_shell(ctx, name) do
    assert {:ok, shell} =
             Actions.run(
               "open_terminal",
               %{"directory_id" => ctx.directory.id, "name" => name},
               ctx.owner
             )

    session = Store.get(ShellSession, shell.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)
    shell
  end

  defp assert_output(expected, output \\ "") do
    if String.contains?(output, expected) do
      :ok
    else
      receive do
        {:terminal_output, encoded} -> assert_output(expected, output <> Base.decode64!(encoded))
        {:terminal_control, _} -> assert_output(expected, output)
      after
        5000 -> flunk("Missing #{inspect(expected)} in #{inspect(output)}")
      end
    end
  end
end
