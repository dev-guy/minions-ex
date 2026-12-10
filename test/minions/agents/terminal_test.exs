defmodule Minions.Agents.TerminalTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{Runtime, Terminal}

  @moduletag skip: is_nil(System.find_executable("tmux"))

  setup do
    root = Path.join(System.tmp_dir!(), "minions-terminal-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    binary = Path.join(root, "fake-codex")

    # Records how it was launched beside itself, then serves line commands.
    File.write!(binary, ~S"""
    #!/usr/bin/env elixir
    launch = %{argv: System.argv(), cwd: File.cwd!(), env: System.get_env()}
    File.write!(Path.join(Path.dirname(__ENV__.file), "launch.etf"), :erlang.term_to_binary(launch))

    defmodule FakeCodex do
      def loop do
        case IO.gets("") do
          line when is_binary(line) -> line |> String.trim() |> handle()
          _ -> :ok
        end
      end

      defp handle("quit"), do: :ok
      defp handle("exit " <> code), do: System.halt(String.to_integer(code))
      defp handle("signal " <> name), do: System.cmd("kill", ["-" <> name, System.pid()])

      defp handle("wrap-test"), do: reply("WRAPPED_" <> String.duplicate("x", 100))
      defp handle("color-test"), do: reply("\e[1;31mTEST_AGENT_STYLED\e[0m")

      defp handle("key-test") do
        :ok = :shell.start_interactive({:noshell, :raw})
        # Like Codex, request extended keys so tmux forwards modified keys.
        IO.write("\e[>4;2mTEST_KEYS_READY\r\n")

        for _ <- 1..2,
            do: IO.write("TEST_KEY:" <> Base.encode16(IO.binread(:stdio, 64), case: :lower) <> "\r\n")

        :ok = :shell.start_interactive({:noshell, :cooked})
        loop()
      end

      defp handle(line), do: reply("TEST_AGENT_REPLY:" <> line)

      defp reply(text) do
        IO.puts(text)
        loop()
      end
    end

    IO.puts("TEST_AGENT_READY")
    FakeCodex.loop()
    """)

    File.chmod!(binary, 0o700)
    # The agent must not inherit a dashboard assistant's Codex identity.
    System.put_env("CODEX_MINIONS_TEST_IDENTITY", "dashboard")
    Application.put_env(:minions, :agent_executables, %{"codex" => binary})
    id = Ash.UUID.generate()
    session = %{id: id, tmux_name: "test-agent-#{id}"}

    run = %{
      agent: "codex",
      model: "test-model",
      effort: "medium",
      skill: "my-skills:bot-review",
      inputs: %{
        arguments: ~s({"pr_url":"https://github.com/example/app/pull/1","reviewers":["bob"]})
      }
    }

    :ok = Runtime.start(session, run, root, 20_000)

    # Selection assertions must not depend on the running tmux server's theme.
    {_, 0} =
      Minions.LocalGit.Command.run(Runtime.executable!("tmux"), [
        "-L",
        Runtime.socket(),
        "set-window-option",
        "-t",
        session.tmux_name,
        "mode-style",
        "fg=black,bg=yellow"
      ])

    on_exit(fn ->
      Runtime.stop(session.tmux_name)
      System.delete_env("CODEX_MINIONS_TEST_IDENTITY")
      Application.delete_env(:minions, :agent_executables)
      File.rm_rf!(root)
    end)

    %{session: session, root: root, run: run}
  end

  test "double-click selects a whole word across terminal wraps", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.resize(terminal, 40, 10)
    assert :ok = Terminal.input(terminal, "wrap-test\r")
    assert_output("WRAPPED_")
    click = "\e[<0;3;3M\e[<0;3;3m"
    assert :ok = Terminal.input(terminal, click <> click)
    assert_output("\e[30m\e[43m")

    {selection, 0} =
      Minions.LocalGit.Command.run(
        Runtime.executable!("tmux"),
        [
          "-L",
          Runtime.socket(),
          "display-message",
          "-p",
          "-t",
          ctx.session.tmux_name,
          ~S(#{selection_start_y}:#{selection_end_y}:#{copy_cursor_word})
        ]
      )

    [first, last, word] = String.trim(selection) |> String.split(":", parts: 3)
    refute first == last
    assert word == "WRAPPED_" <> String.duplicate("x", 100)
  end

  test "clearing scrollback removes old output for all viewers and keeps the process running",
       ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    assert {:error, _} = Terminal.clear_history(terminal)
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.resize(terminal, 90, 10)
    assert :ok = Terminal.input(terminal, Enum.map_join(1..80, "", &"history#{&1}\r"))
    assert_output("TEST_AGENT_REPLY:history80")
    assert {:ok, before_clear} = Terminal.history(terminal)
    assert before_clear =~ "TEST_AGENT_READY"

    supervisor = start_supervised!(Task.Supervisor)
    test_pid = self()

    viewer =
      Task.Supervisor.async_nolink(supervisor, fn ->
        Terminal.subscribe(terminal)
        assert {:error, _} = Terminal.clear_history(terminal)
        send(test_pid, :viewer_ready)
        assert_receive :terminal_history_cleared
        assert {:ok, history} = Terminal.history(terminal)
        refute history =~ "TEST_AGENT_READY"
        :ok
      end)

    assert_receive :viewer_ready
    assert :ok = Terminal.clear_history(terminal)
    assert_receive :terminal_history_cleared
    assert {:ok, after_clear} = Terminal.history(terminal)
    refute after_clear =~ "TEST_AGENT_READY"
    assert after_clear =~ "TEST_AGENT_REPLY:history80"
    assert :ok = Task.await(viewer)
    assert :ok = Terminal.input(terminal, "still-running\r")
    assert_output("TEST_AGENT_REPLY:still-running")
    replay = Terminal.subscribe(terminal)
    assert Base.decode64!(replay.output) =~ "\e[3J"
  end

  test "view-only history preserves terminal styling when requested", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    assert {:error, "Attach first."} = Terminal.history(terminal, true)
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.input(terminal, "color-test\r")
    assert_output("TEST_AGENT_STYLED")
    assert :ok = Terminal.release_control(terminal)
    assert {:ok, plain} = Terminal.history(terminal)
    assert {:ok, styled} = Terminal.history(terminal, true)
    assert styled =~ "TEST_AGENT_STYLED"
    assert styled =~ ~r/\e\[[0-9;]*m/
    refute plain =~ "\e["
    assert String.replace(styled, ~r/\e\[[0-9;]*m/, "") == plain
  end

  test "releasing an edge selection stops scrolling and permits clearing the highlight", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.resize(terminal, 90, 28)
    lines = Enum.map_join(1..80, "", &"history#{&1}\r")
    assert :ok = Terminal.input(terminal, lines)
    assert_output("TEST_AGENT_REPLY:history80")

    assert {_, 0} =
             Minions.LocalGit.Command.run(
               Runtime.executable!("tmux"),
               ["-L", Runtime.socket(), "copy-mode", "-u", "-t", ctx.session.tmux_name]
             )

    assert :ok = Terminal.input(terminal, "\e[<0;2;5M\e[<32;2;28M")
    assert_output("\e[30m\e[43m")
    assert :ok = Terminal.input(terminal, "\e[<0;2;28m")
    assert_output("\e[28;2H")

    {cursor, 0} =
      Minions.LocalGit.Command.run(
        Runtime.executable!("tmux"),
        [
          "-L",
          Runtime.socket(),
          "display-message",
          "-p",
          "-t",
          ctx.session.tmux_name,
          ~S(#{copy_cursor_x}:#{copy_cursor_y}:#{selection_end_x}:#{selection_end_y}:#{history_size}:#{scroll_position})
        ]
      )

    [x, y, end_x, end_y, history_size, offset] =
      String.trim(cursor) |> String.split(":") |> Enum.map(&String.to_integer/1)

    assert {x, y} == {1, 27}
    assert end_x == x
    assert end_y == history_size - offset + y
    position = scroll_position(ctx.session)
    assert_stopped_scrolling(ctx.session, position, System.monotonic_time(:millisecond) + 250)
    assert :ok = Terminal.clear_selection(terminal)
    assert scroll_position(ctx.session) == position
    assert :ok = Terminal.clear_selection(terminal, true)
    assert scroll_position(ctx.session) == ""
  end

  test "an attached viewer can explicitly take control from another connection", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    supervisor = start_supervised!(Task.Supervisor)

    task =
      Task.Supervisor.async_nolink(supervisor, fn ->
        assert {:error, "Attach first."} = Terminal.take_control(terminal)
        Terminal.subscribe(terminal)
        assert {:error, _} = Terminal.control(terminal)
        Terminal.take_control(terminal)
      end)

    assert :ok = Task.await(task)
    assert {:error, _} = Terminal.input(terminal, "old-writer\r")
  end

  test "the controller's resize repaints the screen even when the size is unchanged", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.resize(terminal, 90, 28)
    assert :ok = Terminal.input(terminal, "hello\r")
    assert_output("TEST_AGENT_REPLY:hello")
    drain_output()

    assert :ok = Terminal.resize(terminal, 90, 28)
    # tmux repaints for other reasons within a few seconds, so only a prompt one counts.
    assert repainted?("TEST_AGENT_REPLY:hello", "", System.monotonic_time(:millisecond) + 1000)
  end

  test "a real PTY supports input, resize, writer exclusivity and reconnect without restarting Codex",
       ctx do
    terminal = start_supervised!({Terminal, ctx.session}, id: :first_attachment)
    assert {:error, "Attach first."} = Terminal.history(terminal)
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.resize(terminal, 90, 28)
    assert :ok = Terminal.input(terminal, "hello\r")
    assert_output("TEST_AGENT_REPLY:hello")
    assert {:ok, history} = Terminal.history(terminal)
    assert history =~ "TEST_AGENT_REPLY:hello"

    supervisor = start_supervised!(Task.Supervisor)

    task =
      Task.Supervisor.async_nolink(supervisor, fn ->
        Terminal.subscribe(terminal)
        assert {:ok, history} = Terminal.history(terminal)
        assert history =~ "TEST_AGENT_REPLY:hello"

        {Terminal.control(terminal), Terminal.input(terminal, "should-not-type\r"),
         Terminal.release_control(terminal)}
      end)

    assert {{:error, _}, {:error, _}, {:error, _}} = Task.await(task)

    stop_supervised!(:first_attachment)
    assert Runtime.alive?(ctx.session.tmux_name)
    second = start_supervised!({Terminal, ctx.session}, id: :second_attachment)
    Terminal.subscribe(second)
    assert :ok = Terminal.control(second)
    assert :ok = Terminal.input(second, "again\r")
    assert_output("TEST_AGENT_REPLY:again")

    launch = launch(ctx.root)
    assert "--sandbox" in launch.argv
    refute "--dangerously-bypass-approvals-and-sandbox" in launch.argv
    assert "test-model" in launch.argv
    refute "mcp_servers.slack.enabled=false" in launch.argv
    invocation = Runtime.invocation(ctx.run)
    refute invocation in launch.argv

    assert "$my-skills:bot-review " <> rest = invocation
    arguments = String.replace_suffix(rest, " " <> Runtime.plain_prompt(), "")

    assert Jason.decode!(arguments) == %{
             "pr_url" => "https://github.com/example/app/pull/1",
             "reviewers" => ["bob"]
           }

    assert is_nil(Runtime.exit_code(ctx.session.tmux_name))
    assert :ok = Runtime.stop(ctx.session.tmux_name)
    refute Runtime.alive?(ctx.session.tmux_name)
  end

  test "Codex starts without a shell, Codex identity variables, or tmux's TERM", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    launch = launch(ctx.root)
    assert launch.cwd == Minions.LocalGit.Paths.canonical!(ctx.root)
    assert launch.env["TERM"] == "xterm-256color"
    assert Enum.filter(Map.keys(launch.env), &String.starts_with?(&1, "CODEX_")) == []
  end

  test "an exited Codex keeps its pane and reports its exit code", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert is_nil(Runtime.exit_code(ctx.session.tmux_name))
    assert :ok = Terminal.input(terminal, "exit 3\r")
    assert_output("Codex exited (status 3).")
    assert Runtime.exit_code(ctx.session.tmux_name) == 3
    refute_receive :terminal_closed, 500
    assert Runtime.alive?(ctx.session.tmux_name)
  end

  test "a Codex that exits cleanly closes its session and records the exit", ctx do
    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "terminal-owner@example.test"})

    directory =
      Ash.Seed.seed!(Minions.Workflow.WorkingDirectory, %{path: ctx.root, kind: "clone"})

    session =
      Ash.Seed.seed!(Minions.Agents.Session, %{
        owner_id: owner.id,
        directory_id: directory.id,
        tmux_name: ctx.session.tmux_name
      })

    run =
      Ash.Seed.seed!(Minions.Agents.ActionRun, %{
        session_id: session.id,
        skill: "my-skills:bot-review",
        agent: "codex",
        status: "running",
        model: "test-model",
        effort: "medium",
        inputs: %{}
      })

    terminal = start_supervised!({Terminal, session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.input(terminal, "exit 0\r")
    assert_receive :terminal_closed, 5000
    refute Runtime.alive?(ctx.session.tmux_name)
    assert Ash.get!(Minions.Agents.Session, session.id).closed_at
    assert Ash.get!(Minions.Agents.ActionRun, run.id).status == "exited"
  end

  test "a Codex killed by a signal reports 128 plus the signal number", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY", "", ctx.session.tmux_name)
    assert :ok = Terminal.input(terminal, "signal KILL\r")
    assert_output("Codex exited (signal")
    assert Runtime.exit_code(ctx.session.tmux_name) == 137
  end

  test "Shift+Enter stays distinct from Enter through the real tmux attachment", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    assert :ok = Terminal.control(terminal)
    assert_output("TEST_AGENT_READY")
    assert :ok = Terminal.input(terminal, "key-test\r")
    assert_output("TEST_KEYS_READY")
    assert :ok = Terminal.input(terminal, "\e[13;2u")
    assert_output("TEST_KEY:1b5b31333b3275")
    assert :ok = Terminal.input(terminal, "\r")
    assert_output("TEST_KEY:0d")
  end

  defp assert_output(expected, output \\ "", tmux_name \\ nil) do
    if String.contains?(output, expected) do
      :ok
    else
      receive do
        {:terminal_output, encoded} ->
          assert_output(expected, output <> Base.decode64!(encoded), tmux_name)

        {:terminal_control, _} ->
          assert_output(expected, output, tmux_name)
      after
        5000 ->
          flunk(
            "Terminal did not output #{inspect(expected)}. Exit code #{inspect(tmux_name && Runtime.exit_code(tmux_name))}. Got #{inspect(output)}"
          )
      end
    end
  end

  defp repainted?(expected, output, deadline) do
    receive do
      {:terminal_output, encoded} ->
        output = output <> Base.decode64!(encoded)
        String.contains?(output, expected) or repainted?(expected, output, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> false
    end
  end

  # Waits for the terminal to go quiet, so later output is new.
  defp drain_output do
    receive do
      {:terminal_output, _} -> drain_output()
      {:terminal_control, _} -> drain_output()
    after
      500 -> :ok
    end
  end

  defp launch(root),
    do: root |> Path.join("launch.etf") |> File.read!() |> :erlang.binary_to_term()

  defp scroll_position(session) do
    {position, 0} =
      Minions.LocalGit.Command.run(
        Runtime.executable!("tmux"),
        [
          "-L",
          Runtime.socket(),
          "display-message",
          "-p",
          "-t",
          session.tmux_name,
          ~S(#{scroll_position})
        ]
      )

    position
  end

  defp assert_stopped_scrolling(session, position, deadline) do
    assert scroll_position(session) == position
    remaining = max(0, deadline - System.monotonic_time(:millisecond))

    receive do
      {:terminal_output, _} -> assert_stopped_scrolling(session, position, deadline)
    after
      remaining -> assert scroll_position(session) == position
    end
  end
end
