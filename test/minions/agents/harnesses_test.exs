defmodule Minions.Agents.HarnessesTest do
  # Changes harness rows, which the cache outlives.
  use Minions.DataCase, async: false
  alias Minions.Agents.{Actions, Harness, Harnesses, Runtime}

  setup do
    Harnesses.invalidate()
    on_exit(&Harnesses.invalidate/0)
    root = Path.join(System.tmp_dir!(), "minions-harness-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "harness-owner@example.test"})
    %{root: root, owner: owner}
  end

  defp configure(key, attrs),
    do: Harnesses.get!(key) |> Ash.Changeset.for_update(:configure, attrs) |> Ash.update()

  defp fake(root, name) do
    path = Path.join(root, name)
    File.write!(path, "#!/bin/sh\n")
    File.chmod!(path, 0o700)
    path
  end

  test "the migration seeds Claude, Codex and Antigravity in menu order" do
    assert [claude, codex, antigravity] = Harnesses.all()
    assert {claude.key, claude.label, claude.executable} == {"claude", "Claude", "claude"}
    assert {codex.key, codex.label, codex.executable} == {"codex", "Codex", "codex"}
    assert "ultra" in codex.efforts
    refute "ultra" in claude.efforts

    # The key is not the command.
    assert {antigravity.key, antigravity.label, antigravity.executable} ==
             {"antigravity", "Antigravity", "agy"}

    assert antigravity.enabled
    assert is_nil(antigravity.default_model)
    assert antigravity.color == "teal"
    assert Enum.map(Harnesses.enabled(), & &1.key) == ~w(claude codex antigravity)
  end

  test "configure validates and refreshes the cache" do
    assert Harnesses.label("codex") == "Codex"
    assert {:ok, _} = configure("codex", %{label: "Codex CLI", position: 9})
    assert Harnesses.label("codex") == "Codex CLI"
    assert List.last(Harnesses.all()).key == "codex"

    assert {:error, _} = configure("claude", %{default_effort: "ultra"})
    assert {:error, _} = configure("claude", %{color: "neon"})
    assert {:error, _} = configure("claude", %{executable: "has space"})
    assert {:error, _} = configure("claude", %{default_model: "bad model"})

    assert {:ok, _} = configure("codex", %{enabled: false})
    assert {:ok, _} = configure("antigravity", %{enabled: false})
    assert {:error, _} = configure("claude", %{enabled: false})
    assert Enum.map(Harnesses.enabled(), & &1.key) == ["claude"]

    # A disabled harness keeps its label for old runs.
    assert Harnesses.label("codex") == "Codex CLI"
  end

  test "an unknown key shows as itself and fails to run" do
    assert Harnesses.label("gemini") == "gemini"

    assert_raise Minions.Workflow.Error, ~r/no gemini harness/, fn ->
      Harnesses.get!("gemini")
    end
  end

  test "installed follows the executable, by name or absolute path", ctx do
    installed = fn key ->
      Ash.read!(Harness, action: :list, load: [:installed])
      |> Enum.find(&(&1.key == key))
      |> Map.fetch!(:installed)
    end

    assert {:ok, _} = configure("antigravity", %{executable: "sh"})
    assert installed.("antigravity")
    assert {:ok, _} = configure("antigravity", %{executable: "minions-no-such-cli"})
    refute installed.("antigravity")
    assert {:ok, _} = configure("antigravity", %{executable: fake(ctx.root, "agy")})
    assert installed.("antigravity")
    assert {:ok, _} = configure("antigravity", %{executable: Path.join(ctx.root, "missing")})
    refute installed.("antigravity")
  end

  test "capabilities come from the adapter" do
    [harness] =
      Harness
      |> Ash.read!(action: :list, load: [:capabilities])
      |> Enum.filter(&(&1.key == "antigravity"))

    assert harness.capabilities == %{
             inline: false,
             retry: false,
             skills: true,
             pr_assessment: true,
             inbox: false
           }

    assert Harnesses.capabilities("codex").retry
    refute Harnesses.capabilities("claude").retry
  end

  test "every harness's leftover variables are scrubbed" do
    for name <- ~w(CODEX_HOME CLAUDECODE ANTIGRAVITY_CSRF_TOKEN AGY_CLI_DISABLE_AUTO_UPDATE),
        do: assert(Harnesses.scrubbed_env?(name), name)

    refute Harnesses.scrubbed_env?("MINIONS_LAUNCH_ID")
    refute Harnesses.scrubbed_env?("PATH")
  end

  describe "Antigravity argv" do
    setup ctx do
      agy = fake(ctx.root, "agy")
      {:ok, _} = configure("antigravity", %{executable: agy})
      %{agy: agy}
    end

    defp run(overrides) do
      Map.merge(
        %{
          agent: "antigravity",
          skill: "plain",
          model: "gemini-x",
          effort: "high",
          yolo: false,
          fullscreen: true,
          inputs: %{}
        },
        overrides
      )
    end

    test "the executable comes from the row, and an empty prompt adds no -i", ctx do
      assert Runtime.agent_argv(run(%{}), "/cwd", ["ignored"]) ==
               [ctx.agy, "--model", "gemini-x", "--effort", "high"]
    end

    test "YOLO and the shared prompt", ctx do
      {:ok, _} = Minions.Workflow.PromptSettings.save("Be careful.")

      assert Runtime.agent_argv(run(%{yolo: true}), "/cwd", []) ==
               [ctx.agy, "--model", "gemini-x", "--effort", "high"] ++
                 ["--dangerously-skip-permissions"] ++
                 ["-i", ~s|Shared instructions (JSON string): "Be careful."|]
    end
  end

  describe "launching" do
    test "a missing, unknown or disabled harness fails instead of running Codex", ctx do
      target = %{"directory_id" => Ash.UUID.generate()}

      for params <- [target, Map.put(target, "harness", "nope")] do
        assert {:error, %{code: "unknown_harness"}} =
                 Actions.run("start_harness", params, ctx.owner)
      end

      assert {:ok, _} = configure("antigravity", %{enabled: false})

      assert {:error, %{code: "unknown_harness"}} =
               Actions.run("start_harness", Map.put(target, "harness", "antigravity"), ctx.owner)

      assert {:error, %{code: "unknown_harness"}} =
               Actions.run("harness_details", %{"harness" => "antigravity"}, ctx.owner)
    end

    test "an effort outside the harness's list fails", ctx do
      params = %{
        "directory_id" => Ash.UUID.generate(),
        "harness" => "claude",
        "effort" => "ultra"
      }

      assert {:error, %{code: "invalid_effort"}} =
               Actions.run("start_harness", params, ctx.owner)
    end

    test "Antigravity's details have no default model", ctx do
      assert {:ok, details} =
               Actions.run("harness_details", %{"harness" => "antigravity"}, ctx.owner)

      assert details.profile == %{model: nil, effort: "medium"}
    end

    test "fullscreen is remembered per harness", ctx do
      owner =
        Ash.update!(ctx.owner, %{fullscreen_harnesses: ["antigravity"]},
          action: :update_fullscreen,
          actor: ctx.owner
        )

      assert {:ok, %{fullscreen: true}} =
               Actions.run("harness_details", %{"harness" => "antigravity"}, owner)

      assert {:ok, %{fullscreen: false}} =
               Actions.run("harness_details", %{"harness" => "codex"}, owner)
    end
  end
end
