defmodule Minions.Agents.AntigravityHooksTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{AntigravityHooks, Harnesses}

  @moduletag skip: is_nil(System.find_executable("node"))

  setup do
    root = Path.join(System.tmp_dir!(), "minions-agy-hooks-#{Ash.UUID.generate()}")
    config = Path.join(root, "config")
    Application.put_env(:minions, :antigravity_config_dir, config)

    Application.put_env(:minions, :agent_notifications,
      enabled: true,
      root: Path.join(root, "notifications")
    )

    Harnesses.invalidate()

    on_exit(fn ->
      Application.delete_env(:minions, :antigravity_config_dir)
      Application.delete_env(:minions, :agent_notifications)
      Harnesses.invalidate()
      File.rm_rf!(root)
    end)

    %{root: root, config: config}
  end

  defp file(ctx), do: Jason.decode!(File.read!(Path.join(ctx.config, "hooks.json")))

  test "connecting adds one entry; again changes nothing; disconnecting removes the file",
       ctx do
    refute AntigravityHooks.installed?()
    refute Harnesses.capabilities("antigravity").inbox

    assert :ok = AntigravityHooks.install()
    first = file(ctx)
    assert :ok = AntigravityHooks.install()
    assert file(ctx) == first

    entry = first["minions-inbox"]

    assert [%{"matcher" => "^ask_question$", "hooks" => [%{"command" => question}]}] =
             entry["PreToolUse"]

    assert question =~ "'antigravity' 'question'"
    assert [%{"command" => stop}] = entry["Stop"]
    assert stop =~ "'antigravity' 'stop'"
    assert [%{"command" => prompt}] = entry["PreInvocation"]
    assert prompt =~ "'antigravity' 'prompt_submit'"
    assert AntigravityHooks.installed?()
    assert Harnesses.capabilities("antigravity").inbox

    assert :ok = AntigravityHooks.uninstall()
    refute File.exists?(Path.join(ctx.config, "hooks.json"))
    assert :ok = AntigravityHooks.uninstall()
  end

  test "the user's own hooks and file mode stay as they were", ctx do
    File.mkdir_p!(ctx.config)
    path = Path.join(ctx.config, "hooks.json")
    mine = %{"lint" => %{"PostToolUse" => [%{"type" => "command", "command" => "lint.sh"}]}}
    File.write!(path, Jason.encode!(mine))
    File.chmod!(path, 0o644)

    assert :ok = AntigravityHooks.install()
    assert Map.keys(file(ctx)) == ["lint", "minions-inbox"]
    assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o644

    assert :ok = AntigravityHooks.uninstall()
    assert file(ctx) == mine
  end

  test "a symlinked file or directory, or a file that isn't an object, is refused", ctx do
    File.mkdir_p!(ctx.root)
    elsewhere = Path.join(ctx.root, "elsewhere.json")
    File.write!(elsewhere, "{}")
    File.mkdir_p!(ctx.config)
    File.ln_s!(elsewhere, Path.join(ctx.config, "hooks.json"))

    assert_raise Minions.Workflow.Error, ~r/regular file/, &AntigravityHooks.install/0
    assert File.read!(elsewhere) == "{}"

    File.rm!(Path.join(ctx.config, "hooks.json"))
    File.write!(Path.join(ctx.config, "hooks.json"), "[1]")
    assert_raise Minions.Workflow.Error, ~r/JSON object/, &AntigravityHooks.install/0

    File.rm_rf!(ctx.config)
    real = Path.join(ctx.root, "real-config")
    File.mkdir_p!(real)
    File.ln_s!(real, ctx.config)
    assert_raise Minions.Workflow.Error, ~r/isn't a directory/, &AntigravityHooks.install/0
    assert File.ls!(real) == []
  end

  test "connecting needs the inbox to be on" do
    Application.put_env(:minions, :agent_notifications, enabled: false)
    assert_raise Minions.Workflow.Error, ~r/Turn on the agent inbox/, &AntigravityHooks.install/0
  end
end
