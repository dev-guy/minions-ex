# Pins how Claude and Codex are launched, so moving launch code changes none of it.
defmodule Minions.Agents.LaunchCharacterizationTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{Notifications, Runtime}

  setup do
    root = Path.join(System.tmp_dir!(), "minions-argv-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)

    executables =
      for key <- ~w(claude codex), into: %{} do
        path = Path.join(root, "fake-#{key}")
        File.write!(path, "#!/bin/sh\n")
        File.chmod!(path, 0o700)
        {key, path}
      end

    put_executables(executables)

    on_exit(fn ->
      put_executables(nil)
      File.rm_rf!(root)
    end)

    %{exe: executables, env: System.find_executable("env")}
  end

  defp put_executables(nil), do: Application.delete_env(:minions, :agent_executables)
  defp put_executables(map), do: Application.put_env(:minions, :agent_executables, map)

  defp run(agent, overrides \\ %{}) do
    Map.merge(
      %{
        agent: agent,
        skill: "plain",
        model: "m1",
        effort: "high",
        yolo: false,
        fullscreen: false,
        inputs: %{}
      },
      overrides
    )
  end

  defp save_prompt(text), do: {:ok, _} = Minions.Workflow.PromptSettings.save(text)

  describe "Claude argv" do
    test "inline, prompted, no prompt", ctx do
      assert Runtime.agent_argv(run("claude"), "/cwd", []) ==
               [ctx.env, "CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1", ctx.exe["claude"]] ++
                 ["--model", "m1", "--effort", "high"]
    end

    test "fullscreen, YOLO, hooks and the shared prompt", ctx do
      save_prompt("Be careful.")

      argv =
        Runtime.agent_argv(
          run("claude", %{fullscreen: true, yolo: true}),
          "/cwd",
          ["--settings", "/hooks.json"]
        )

      assert argv ==
               [ctx.exe["claude"], "--model", "m1", "--effort", "high"] ++
                 ["--dangerously-skip-permissions", "--settings", "/hooks.json"] ++
                 [~s|Shared instructions (JSON string): "Be careful."|]
    end

    test "every combination of YOLO, fullscreen and hooks", ctx do
      for yolo <- [true, false], fullscreen <- [true, false], hooks <- [[], ["--h"]] do
        argv =
          Runtime.agent_argv(run("claude", %{yolo: yolo, fullscreen: fullscreen}), "/c", hooks)

        expected =
          if(fullscreen, do: [], else: [ctx.env, "CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1"]) ++
            [ctx.exe["claude"], "--model", "m1", "--effort", "high"] ++
            if(yolo, do: ["--dangerously-skip-permissions"], else: []) ++ hooks

        assert argv == expected
      end
    end

    test "a skill run puts instructions in the system prompt", ctx do
      save_prompt("Shared.")

      run =
        run("claude", %{
          skill: "review",
          inputs: %{"arguments" => "PR 7", "additional_prompt" => "Be brief."}
        })

      assert Enum.take(Runtime.agent_argv(run, "/c", []), -3) == [
               "--append-system-prompt",
               ~s|Shared instructions (JSON string): "Shared." Additional instructions (JSON string): "Be brief."|,
               "/review PR 7"
             ]

      assert Enum.take(Runtime.agent_argv(%{run | inputs: %{}}, "/c", []), -1) == [
               "/review"
             ]

      assert ctx.exe["claude"] in Runtime.agent_argv(run, "/c", [])
    end
  end

  describe "Codex argv" do
    test "every combination of YOLO, fullscreen and hooks", ctx do
      for yolo <- [true, false], fullscreen <- [true, false], hooks <- [[], ["-c", "h"]] do
        argv =
          Runtime.agent_argv(run("codex", %{yolo: yolo, fullscreen: fullscreen}), "/cwd", hooks)

        expected =
          [ctx.exe["codex"]] ++
            if(fullscreen, do: [], else: ["--no-alt-screen"]) ++
            if(yolo,
              do: ["--dangerously-bypass-approvals-and-sandbox"],
              else: ["--sandbox", "workspace-write", "--ask-for-approval", "on-request"]
            ) ++
            hooks ++
            ["--model", "m1", "-c", ~s(model_reasoning_effort="high")] ++
            ["--enable", "multi_agent", "-C", "/cwd"]

        assert argv == expected
      end
    end
  end

  test "resume selects an exact conversation without replaying a prompt", ctx do
    id = Ash.UUID.generate()
    inputs = %{"resume_conversation_id" => id, "additional_prompt" => "do not replay"}

    codex = Runtime.agent_argv(run("codex", %{inputs: inputs}), "/checkout", ["-c", "hooks"])
    assert [exe, "resume" | _] = codex
    assert exe == ctx.exe["codex"]
    assert Enum.take(codex, -3) == ["-C", "/checkout", id]
    assert "--last" not in codex
    refute String.contains?(Enum.join(codex, " "), "do not replay")

    claude = Runtime.agent_argv(run("claude", %{inputs: inputs}), "/checkout", [])
    assert Enum.take(claude, -2) == ["--resume", id]
    assert "--continue" not in claude
    refute String.contains?(Enum.join(claude, " "), "do not replay")

    agy = Runtime.agent_argv(run("antigravity", %{inputs: inputs}), "/checkout", [])
    assert Enum.take(agy, -2) == ["--conversation", id]
    assert "--continue" not in agy
    assert "-i" not in agy
    refute String.contains?(Enum.join(agy, " "), "do not replay")
  end

  describe "invocation" do
    test "a plain run sends only its instructions" do
      assert Runtime.invocation(run("codex")) == ""
      assert Runtime.invocation(run("claude")) == ""

      save_prompt("Shared.")

      assert Runtime.invocation(run("codex", %{inputs: %{"additional_prompt" => "More."}})) ==
               ~s|Shared instructions (JSON string): "Shared." Additional instructions (JSON string): "More."|
    end

    test "a Codex skill run mentions the skill, then the instructions" do
      run = run("codex", %{skill: "review", inputs: %{"arguments" => "PR 7"}})
      assert Runtime.invocation(run) == "$review PR 7"

      save_prompt("Shared.")

      assert Runtime.invocation(run) ==
               ~s|$review PR 7 Shared instructions (JSON string): "Shared."|
    end

    test "Claude skills use a slash" do
      assert Runtime.skill_invocation(run("claude", %{skill: "review", inputs: %{}})) ==
               "/review"
    end
  end

  describe "notification hook arguments" do
    test "Claude adds its settings file" do
      assert Notifications.agent_args("claude", %{}) ==
               ["--settings", Notifications.claude_settings_path()]
    end

    test "Codex adds one config layer per hook event" do
      hooks = %{launcher: "/bin/minions-agent-hook", spool: "/spool"}
      args = Notifications.agent_args("codex", hooks)

      assert Enum.take_every(args, 2) == ["-c", "-c", "-c", "-c"]

      assert Enum.at(args, 1) ==
               ~s|hooks.PermissionRequest=[{hooks=[{type="command",command="'/bin/minions-agent-hook' '/spool' 'codex' 'permission_request'",timeout=10,statusMessage="Minions inbox: approval requests"}]}]|

      assert Enum.at(args, 7) ==
               ~s|hooks.PreToolUse=[{matcher="^request_user_input(_async)?$",hooks=[{type="command",command="'/bin/minions-agent-hook' '/spool' 'codex' 'question'",timeout=10,statusMessage="Minions inbox: questions"}]}]|
    end

    test "Claude's settings file matches its question tool" do
      hooks = %{launcher: "/l", spool: "/s"}
      settings = Notifications.claude_settings(hooks)

      assert settings["hooks"]["PreToolUse"] == [
               %{
                 "matcher" => "^AskUserQuestion$",
                 "hooks" => [
                   %{
                     "type" => "command",
                     "command" => "'/l' '/s' 'claude_code' 'question'",
                     "timeout" => 10
                   }
                 ]
               }
             ]

      assert Map.keys(settings["hooks"]) ==
               ~w(PermissionRequest PreToolUse Stop UserPromptSubmit)
    end
  end
end
