defmodule Minions.Agents.HarnessSettingsTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{Actions, Harnesses, Profiles, Runtime, SkillDefinition, SkillTransfer}
  alias Minions.Workflow.{AgentSettings, ReviewCheckSettings, Store}

  setup do
    Harnesses.invalidate()
    on_exit(&Harnesses.invalidate/0)
    Minions.SampleSkills.import!([Minions.SampleSkills.implement()])
    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "settings-owner@example.test"})
    %{owner: owner}
  end

  defp harness(key), do: Harnesses.get!(key)

  describe "profiles" do
    test "a profile's row, then the plain row, then the harness's defaults" do
      claude = harness("claude")

      assert Profiles.resolve(claude, "implement") == %{
               model: "claude-opus-5-5",
               effort: "medium"
             }

      Profiles.save!(claude, "plain", "plain-model", "high")
      assert Profiles.resolve(claude, "implement") == %{model: "plain-model", effort: "high"}

      Profiles.save!(claude, "implement", "skill-model", "max")
      assert Profiles.resolve(claude, "implement") == %{model: "skill-model", effort: "max"}

      # Another harness's rows never leak in.
      assert Profiles.resolve(harness("codex"), "implement").model == "gpt-6.1-sol"
    end

    test "Codex keeps its assessment default as a row" do
      assert Profiles.resolve(harness("codex"), "review_check") ==
               %{model: "gpt-5.6-sol", effort: "medium"}
    end

    test "configure_review_agent validates the harness, profile and effort" do
      run = &Minions.Workflow.Actions.run(:configure_review_agent, &1)
      base = %{harness: "antigravity", profile: "implement", model: "gemini-x", effort: "high"}

      assert {:ok, _} = run.(base)

      assert %{model: "gemini-x"} =
               Store.find(AgentSettings,
                 harness_id: harness("antigravity").id,
                 profile: "implement"
               )

      assert {:error, %{code: "unknown_harness"}} = run.(%{base | harness: "nope"})
      assert {:error, %{code: "invalid_profile"}} = run.(%{base | profile: "missing-skill"})
      assert {:error, %{code: "invalid_effort"}} = run.(%{base | effort: "ultra"})

      assert {:ok, _} = run.(%{base | profile: "review_check"})
      assert {:ok, _} = run.(%{base | harness: "codex", profile: "review_check", effort: "ultra"})
    end

    test "only an enabled harness that can assess pull requests runs them" do
      run = &Minions.Workflow.Actions.run(:set_review_check_harness, %{harness: &1})
      assert {:ok, _} = run.("antigravity")
      assert ReviewCheckSettings.current().harness == "antigravity"
      assert {:ok, _} = run.("claude")

      {:ok, _} =
        harness("antigravity")
        |> Ash.Changeset.for_update(:configure, %{enabled: false})
        |> Ash.update()

      assert {:error, %{code: "unknown_harness"}} = run.("antigravity")
      assert {:error, %{code: "unknown_harness"}} = run.("nope")
      assert ReviewCheckSettings.current().harness == "claude"
    end
  end

  describe "Runs on" do
    defp limit!(harnesses) do
      definition = SkillDefinition.by_key!("implement")

      {:ok, _} =
        definition |> Ash.Changeset.for_update(:update, %{harnesses: harnesses}) |> Ash.update()
    end

    test "an empty list allows every skill-capable harness", ctx do
      for key <- ~w(claude codex antigravity) do
        assert {:error, error} =
                 Actions.run(
                   "start_skill",
                   %{
                     "harness" => key,
                     "key" => "implement",
                     "directory_id" => Ash.UUID.generate()
                   },
                   ctx.owner
                 )

        # It gets past the harness checks to the missing directory.
        refute Map.get(error, :code) in ["harness_not_allowed", "harness_not_supported"]
      end
    end

    test "a limited skill refuses other harnesses and names the allowed ones", ctx do
      limit!(["claude", "antigravity"])

      for operation <- ~w(skill_details preview_skill start_skill) do
        assert {:error, %{code: "harness_not_allowed"} = error} =
                 Actions.run(
                   operation,
                   %{"harness" => "codex", "key" => "implement", "directory_id" => "x"},
                   ctx.owner
                 )

        assert Exception.message(error) =~ "Claude, Antigravity"
      end
    end

    test "only known harness keys are accepted" do
      definition = SkillDefinition.by_key!("implement")

      assert {:error, error} =
               definition
               |> Ash.Changeset.for_update(:update, %{harnesses: ["gemini"]})
               |> Ash.update()

      assert Exception.message(error) =~ "There is no harness named gemini"
    end

    test "export and import keep the list, and an unknown key names itself" do
      limit!(["antigravity"])
      json = Jason.encode!(SkillTransfer.export(["implement"]))
      assert json =~ ~s("harnesses":["antigravity"])

      limit!([])
      assert %{updated: ["implement"]} = SkillTransfer.import!(json, ["implement"])
      assert SkillDefinition.by_key!("implement").harnesses == ["antigravity"]

      bad = String.replace(json, ~s(["antigravity"]), ~s(["gemini"]))

      assert_raise Minions.Workflow.Error, ~r/gemini/, fn ->
        SkillTransfer.import!(bad, ["implement"])
      end
    end
  end

  describe "Antigravity skills" do
    test "the skill command keeps its line; instructions follow on the next" do
      run = %{agent: "antigravity", skill: "review", inputs: %{"arguments" => "PR 7"}}
      assert Runtime.invocation(run) == "/review PR 7"

      {:ok, _} = Minions.Workflow.PromptSettings.save("Shared.")

      assert Runtime.invocation(run) ==
               ~s|/review PR 7\nShared instructions (JSON string): "Shared."|
    end
  end
end
