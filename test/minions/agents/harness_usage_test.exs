defmodule Minions.Agents.HarnessUsageTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{HarnessUsage, Harnesses}

  describe "extract/2" do
    test "keeps only what the command added to the screen" do
      before = "  Banner v1   \n  ~/project\n\n> \n"

      after_command =
        "  Banner v1\n  ~/project\n\n\n\n  Weekly limit: 40% left  \n  Resets Dec 9\n\n> \n"

      assert HarnessUsage.extract(before, after_command) ==
               "Weekly limit: 40% left\n  Resets Dec 9"
    end

    test "collapses runs of blank lines" do
      assert HarnessUsage.extract("", "a\n\n\n\nb\n\n") == "a\n\nb"
    end
  end

  describe "check/1" do
    @describetag skip: is_nil(System.find_executable("tmux"))

    setup do
      root = Path.join(System.tmp_dir!(), "minions-usage-#{Ash.UUID.generate()}")
      File.mkdir_p!(root)
      Application.put_env(:minions, :harness_usage_timeouts, %{start: 10_000, usage: 4_000})
      Harnesses.invalidate()

      on_exit(fn ->
        Application.delete_env(:minions, :agent_executables)
        Application.delete_env(:minions, :harness_usage_timeouts)
        Harnesses.invalidate()
        File.rm_rf!(root)
      end)

      %{root: root}
    end

    defp fake_cli(root, body) do
      binary = Path.join(root, "fake-claude")
      File.write!(binary, "#!/bin/sh\n" <> body)
      File.chmod!(binary, 0o700)
      Application.put_env(:minions, :agent_executables, %{"claude" => binary})
    end

    test "saves what the usage command shows", %{root: root} do
      fake_cli(root, """
      echo "Fake CLI v1"
      printf '> '
      read line
      [ "$line" = "/usage" ] && echo "Weekly limit: 42% left (resets Dec 9)"
      exec sleep 60
      """)

      assert {:ok, harness} = HarnessUsage.check(Harnesses.get!("claude"))
      assert harness.usage =~ "Weekly limit: 42% left (resets Dec 9)"
      refute harness.usage =~ "Fake CLI v1"
      assert harness.usage_error == nil
      assert harness.usage_checked_at
    end

    test "a failed check keeps the last usage and says why", %{root: root} do
      claude = Harnesses.get!("claude")

      {:ok, _} =
        claude
        |> Ash.Changeset.for_update(:configure, %{})
        |> Ash.Changeset.force_change_attribute(:usage, "Weekly limit: 10% left")
        |> Ash.update(authorize?: false)

      # Never shows anything new after the command, not even its echo.
      fake_cli(root, "stty -echo\necho 'Fake CLI v1'\nexec sleep 60\n")

      Harnesses.invalidate()
      assert {:ok, harness} = HarnessUsage.check(Harnesses.get!("claude"))
      assert harness.usage == "Weekly limit: 10% left"
      assert harness.usage_error =~ "didn't finish"
      assert harness.usage_checked_at
    end

    test "a harness that isn't installed fails without starting anything", %{root: root} do
      Application.put_env(:minions, :agent_executables, %{
        "claude" => Path.join(root, "missing")
      })

      assert {:ok, harness} = HarnessUsage.check(Harnesses.get!("claude"))
      assert harness.usage_error =~ "isn't installed"
    end
  end
end
