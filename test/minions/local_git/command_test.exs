defmodule Minions.LocalGit.CommandTest do
  use ExUnit.Case, async: true
  alias Minions.LocalGit.Command

  # Prints JSON on stdout and a hint on stderr, as gh does under an AI agent,
  # then exits with the given status.
  defp script(status) do
    dir = Path.join(System.tmp_dir!(), "minions-command-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    path = Path.join(dir, "tool")

    File.write!(path, """
    #!/bin/sh
    printf '{"ok":true}'
    echo "hint: use gh event listen" >&2
    exit #{status}
    """)

    File.chmod!(path, 0o755)
    path
  end

  test "stderr: :on_failure keeps a warning out of a successful command's output" do
    assert {~s({"ok":true}), 0} = Command.run(script(0), [], stderr: :on_failure)
  end

  test "stderr: :on_failure appends stderr when the command fails" do
    assert {output, 3} = Command.run(script(3), [], stderr: :on_failure)
    assert output == ~s({"ok":true}\nhint: use gh event listen)
  end

  test "by default stderr is merged into the output, as before" do
    assert {output, 0} = Command.run(script(0), [])
    assert output =~ ~s({"ok":true})
    assert output =~ "hint: use gh event listen"
  end

  test "stderr: :on_failure leaves no file behind and keeps the environment" do
    before = Path.wildcard(Path.join(System.tmp_dir!(), "minions-stderr-*"))

    assert {"set", 0} =
             Command.run("sh", ["-c", ~s(printf "$X")], stderr: :on_failure, env: [{"X", "set"}])

    assert Path.wildcard(Path.join(System.tmp_dir!(), "minions-stderr-*")) -- before == []
  end

  # Without EOF, cat would wait until the timeout. The timeout leaves room for a
  # loaded machine; the test is about EOF, not speed.
  test "argument-only commands receive EOF on stdin" do
    assert {"stdin-closed", 0} =
             Command.run("sh", ["-c", "cat; printf 'stdin-closed'"], timeout: 15_000)
  end

  test "JSON stdout can be captured independently of progress on stderr" do
    assert {"json", 0} =
             Command.run("sh", ["-c", "printf progress >&2; printf json"],
               stderr_to_stdout: false
             )
  end
end
