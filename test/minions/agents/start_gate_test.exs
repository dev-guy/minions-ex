defmodule Minions.Agents.StartGateTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{Runtime, Terminal}

  @moduletag skip: is_nil(System.find_executable("tmux"))

  setup do
    root = Path.join(System.tmp_dir!(), "minions-start-gate-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    binary = Path.join(root, "fake-codex")

    size_file = Path.join(root, "size.txt")

    # Records the terminal size it first sees, then stays running.
    File.write!(binary, """
    #!/bin/sh
    stty size > '#{size_file}'
    exec sleep 60
    """)

    File.chmod!(binary, 0o700)
    Application.put_env(:minions, :agent_executables, %{"codex" => binary})
    Application.put_env(:minions, :agent_start_timeout_ms, 30_000)
    id = Ash.UUID.generate()
    session = %{id: id, tmux_name: "test-agent-#{id}"}

    on_exit(fn ->
      Runtime.stop(session.tmux_name)
      Application.delete_env(:minions, :agent_executables)
      Application.put_env(:minions, :agent_start_timeout_ms, 0)
      File.rm_rf!(root)
    end)

    run = %{agent: "codex", model: "test-model", effort: "medium", inputs: %{}}
    :ok = Runtime.start(session, run, root, 20_000)
    %{session: session, size_file: size_file}
  end

  test "an agent first draws at the controlling browser's size", ctx do
    terminal = start_supervised!({Terminal, ctx.session})
    Terminal.subscribe(terminal)
    _ = :sys.get_state(terminal)
    refute File.exists?(ctx.size_file)

    assert :ok = Terminal.control(terminal)
    assert :ok = Terminal.resize(terminal, 97, 31)
    # The pane scrollbar takes one column of the window.
    assert await_size(ctx.size_file, 100) == "31 96"
  end

  # The agent is a separate OS process, so poll for the file it writes.
  defp await_size(file, attempts) do
    case File.read(file) do
      {:ok, size} when size != "" ->
        String.trim(size)

      _ when attempts > 0 ->
        Process.sleep(50)
        await_size(file, attempts - 1)

      _ ->
        flunk("The agent did not start.")
    end
  end
end
