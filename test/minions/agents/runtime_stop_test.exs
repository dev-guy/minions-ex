defmodule Minions.Agents.RuntimeStopTest do
  use ExUnit.Case, async: false
  alias Minions.Agents.Runtime

  @moduletag skip: is_nil(System.find_executable("tmux"))

  setup do
    root = Path.join(System.tmp_dir!(), "minions-runtime-stop-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    name = "test-stop-#{Ash.UUID.generate()}"

    on_exit(fn ->
      Runtime.stop(name)
      File.rm_rf!(root)
    end)

    %{root: root, name: name}
  end

  test "stop ends processes that survive the tmux hangup", %{root: root, name: name} do
    nohup = Path.join(root, "nohup.pid")
    stubborn = Path.join(root, "stubborn.pid")

    # One background job is nohup'd; the other also ignores SIGTERM, so only SIGKILL ends it.
    script = """
    nohup sleep 600 >/dev/null 2>&1 &
    echo $! > '#{nohup}'
    sh -c 'trap "" HUP TERM; exec sleep 600' >/dev/null 2>&1 &
    echo $! > '#{stubborn}'
    exec sleep 600
    """

    {_, 0} =
      System.cmd("tmux", [
        "-L",
        Runtime.socket(),
        "new-session",
        "-d",
        "-s",
        name,
        "sh",
        "-c",
        script
      ])

    pids = Enum.map([nohup, stubborn], &await_pid/1)
    assert Enum.all?(pids, &alive?/1)

    assert :ok = Runtime.stop(name)

    refute Enum.any?(pids, &alive?/1)
  end

  defp await_pid(path, tries \\ 50) do
    case File.read(path) do
      {:ok, pid} when pid != "" ->
        String.trim(pid)

      _ when tries > 0 ->
        Process.sleep(100)
        await_pid(path, tries - 1)
    end
  end

  defp alive?(pid), do: match?({_, 0}, System.cmd("kill", ["-0", pid], stderr_to_stdout: true))
end
