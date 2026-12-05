defmodule Minions.Agents.LaunchOptionsTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.LaunchOptions
  @defaults %{model: "default-model", effort: "medium"}

  test "defaults and explicit per-run overrides" do
    assert LaunchOptions.resolve(@defaults, %{}) ==
             Map.merge(@defaults, %{yolo: false, fullscreen: false})

    assert LaunchOptions.resolve(@defaults, %{
             "model" => "other-model",
             "effort" => "high",
             "yolo" => true,
             "fullscreen" => true
           }) == %{model: "other-model", effort: "high", yolo: true, fullscreen: true}
  end

  test "fullscreen mode defaults to the user's saved choice" do
    defaults = Map.put(@defaults, :fullscreen, true)
    assert LaunchOptions.resolve(defaults, %{}).fullscreen == true
    assert LaunchOptions.resolve(defaults, %{"fullscreen" => false}).fullscreen == false
  end

  test "invalid overrides cannot enable permissions or inject configuration" do
    for params <- [
          %{"yolo" => "true"},
          %{"fullscreen" => "true"},
          %{"model" => "foo\nbar"},
          %{"effort" => "whatever"}
        ] do
      assert_raise Minions.Workflow.Error, fn -> LaunchOptions.resolve(@defaults, params) end
    end
  end

  test "additional instructions are optional, bounded text" do
    assert LaunchOptions.additional_prompt(%{}) == ""
    assert LaunchOptions.additional_prompt(%{"additional_prompt" => "  \n "}) == ""

    assert LaunchOptions.additional_prompt(%{"additional_prompt" => "  First\nSecond  "}) ==
             "First\nSecond"

    for value <- [nil, 123, %{}, String.duplicate("x", 10_001)] do
      assert_raise Minions.Workflow.Error, fn ->
        LaunchOptions.additional_prompt(%{"additional_prompt" => value})
      end
    end
  end

  test "all action prompts preserve optional instructions as one terminal submission" do
    {:ok, _} = Minions.Workflow.PromptSettings.save("Run approved gh commands directly.")

    text = "Focus on saves.\nKeep \"quotes\", $HOME, and `commands` literal.\e[201~"

    for run <- [
          %{skill: "codex", inputs: %{}},
          %{skill: "my-skills:implement", inputs: %{linear_id: "TEST-1"}},
          %{
            skill: "my-skills:bot-review",
            inputs: %{
              pr_url: "https://github.com/example/app/pull/1",
              reviewers: [%{github: "reviewer"}]
            }
          },
          %{
            skill: "my-skills:bot-review",
            inputs: %{pr_url: "https://github.com/example/app/pull/1", reviews_are_in: true}
          }
        ] do
      original = Minions.Agents.Runtime.invocation(run)

      updated =
        Minions.Agents.Runtime.invocation(%{
          run
          | inputs: Map.put(run.inputs, :additional_prompt, text)
        })

      assert updated == LaunchOptions.append_prompt(original, text)

      [^original, encoded] =
        String.split(updated, " Additional instructions (JSON string): ", parts: 2)

      assert Jason.decode!(encoded) == text
      refute updated =~ "\n"
      refute updated =~ "\e"
    end
  end
end
