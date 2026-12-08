defmodule Minions.Agents.PromptSettingsTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.Runtime
  alias Minions.Workflow.PromptSettings

  test "saved guidance follows the skill command" do
    assert {:ok, _} = PromptSettings.save("Run gh directly.\nKeep output in the tool runtime.")

    prompt =
      Runtime.invocation(%{
        agent: "codex",
        skill: "my-skills:implement",
        inputs: %{arguments: "TEST-1"}
      })

    assert prompt ==
             "$my-skills:implement TEST-1 Shared instructions (JSON string): " <>
               Jason.encode!(PromptSettings.current())
  end

  test "there is no prompt until one is saved, then it persists with validation" do
    assert PromptSettings.current() == ""
    assert {:ok, %{prompt: "Custom prompt"}} = PromptSettings.save("Custom prompt")
    assert PromptSettings.current() == "Custom prompt"
    assert {:ok, _} = PromptSettings.save("Replacement")
    assert PromptSettings.current() == "Replacement"
    assert {:error, _} = PromptSettings.save(String.duplicate("x", 10_001))
    assert PromptSettings.current() == "Replacement"
    assert {:ok, %{prompt: ""}} = PromptSettings.save(" ")
    assert PromptSettings.current() == ""
  end

  test "an empty prompt adds no shared instructions" do
    assert {:ok, _} = PromptSettings.save("")
    assert Runtime.invocation(%{agent: "claude", skill: "plain", inputs: %{}}) == ""

    assert Runtime.invocation(%{
             agent: "codex",
             skill: "plain",
             inputs: %{"additional_prompt" => "Hi"}
           }) ==
             ~s|Additional instructions (JSON string): "Hi"|

    assert Runtime.invocation(%{
             agent: "codex",
             skill: "my-skills:implement",
             inputs: %{arguments: "TEST-1"}
           }) ==
             "$my-skills:implement TEST-1"
  end

  test "prompt settings RPC requires a signed-in actor" do
    input =
      Ash.ActionInput.for_action(Minions.Workflow.Commands, :update_prompt_settings, %{
        prompt: "Changed"
      })

    assert {:error, _} = Ash.run_action(input, actor: nil)
    assert PromptSettings.current() == ""
  end
end
