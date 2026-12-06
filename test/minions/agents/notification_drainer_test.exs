defmodule Minions.Agents.NotificationDrainerTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.NotificationDrainer

  setup do
    root = Path.join(System.tmp_dir!(), "minions-drainer-#{Ash.UUID.generate()}")

    on_exit(fn ->
      Application.delete_env(:minions, :agent_notifications)
      File.rm_rf!(root)
    end)

    %{root: root}
  end

  defp start(config) do
    Application.put_env(:minions, :agent_notifications, config)
    pid = start_supervised!(NotificationDrainer)
    _ = :sys.get_state(pid)
    pid
  end

  test "is off, and reports off, unless enabled" do
    Application.put_env(:minions, :agent_notifications, enabled: false)
    assert NotificationDrainer.start_link([]) == :ignore
    assert %{enabled: false, degraded: false} = NotificationDrainer.health()
  end

  @tag skip: is_nil(System.find_executable("node"))
  test "a running drainer is healthy", ctx do
    start(enabled: true, root: ctx.root)
    assert %{enabled: true, degraded: false, message: nil} = NotificationDrainer.health()
  end

  @tag skip: is_nil(System.find_executable("node"))
  test "stalled checks are reported and restarted by the health check", ctx do
    pid = start(enabled: true, root: ctx.root)
    stalled = System.monotonic_time(:millisecond) - 60_000
    :sys.replace_state(pid, &%{&1 | checked_at: stalled})

    assert %{degraded: true, message: "Ingestion had stopped; restarting it."} =
             NotificationDrainer.health()

    # The health check restarted the checks, so the next one clears it.
    _ = :sys.get_state(pid)
    assert %{degraded: false} = NotificationDrainer.health()
  end

  test "a setup failure names its cause and keeps checking", ctx do
    pid = start(enabled: true, root: ctx.root, node_executable: false)

    assert %{degraded: true, message: "Install Node.js so agent hooks can run."} =
             NotificationDrainer.health()

    earlier = System.monotonic_time(:millisecond) - 1_000
    :sys.replace_state(pid, &%{&1 | checked_at: earlier})
    send(pid, :drain)
    assert :sys.get_state(pid).checked_at > earlier
  end

  test "a directory minions can't create is reported with a pointer to the log", ctx do
    File.write!(ctx.root, "a file where the directory should be")
    start(enabled: true, root: ctx.root, node_executable: "/bin/sh")

    assert %{degraded: true, message: message} = NotificationDrainer.health()
    assert message =~ ~r/not private|See the server log/
  end
end
