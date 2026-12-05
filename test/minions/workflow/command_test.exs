defmodule Minions.LocalGit.CommandTest do
  use ExUnit.Case, async: true

  test "argument-only commands receive EOF on stdin" do
    assert {"stdin-closed", 0} =
             Minions.LocalGit.Command.run("sh", ["-c", "cat; printf 'stdin-closed'"],
               timeout: 2_000
             )
  end

  test "JSON stdout can be captured independently of progress on stderr" do
    assert {"json", 0} =
             Minions.LocalGit.Command.run("sh", ["-c", "printf progress >&2; printf json"],
               stderr_to_stdout: false
             )
  end
end
