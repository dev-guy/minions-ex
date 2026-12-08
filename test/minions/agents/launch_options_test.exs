defmodule Minions.Agents.LaunchOptionsTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.LaunchOptions
  @defaults %{model: "default-model", effort: "medium"}
  @harness %{label: "Claude", efforts: ~w(low medium high xhigh max)}

  test "defaults and explicit per-run overrides" do
    assert LaunchOptions.resolve(@harness, @defaults, %{}) ==
             Map.merge(@defaults, %{yolo: false, fullscreen: false})

    assert LaunchOptions.resolve(@harness, @defaults, %{
             "model" => "other-model",
             "effort" => "high",
             "yolo" => true,
             "fullscreen" => true
           }) == %{model: "other-model", effort: "high", yolo: true, fullscreen: true}
  end

  test "fullscreen mode defaults to the user's saved choice" do
    defaults = Map.put(@defaults, :fullscreen, true)
    assert LaunchOptions.resolve(@harness, defaults, %{}).fullscreen == true
    assert LaunchOptions.resolve(@harness, defaults, %{"fullscreen" => false}).fullscreen == false
  end

  test "invalid overrides cannot enable permissions or inject configuration" do
    for params <- [
          %{"yolo" => "true"},
          %{"fullscreen" => "true"},
          %{"model" => "foo\nbar"},
          %{"effort" => "whatever"}
        ] do
      assert_raise Minions.Workflow.Error, fn ->
        LaunchOptions.resolve(@harness, @defaults, params)
      end
    end
  end

  test "the effort must be one the harness lists" do
    assert LaunchOptions.resolve(@harness, @defaults, %{"effort" => "max"}).effort == "max"

    error =
      assert_raise Minions.Workflow.Error, fn ->
        LaunchOptions.resolve(@harness, @defaults, %{"effort" => "ultra"})
      end

    assert error.code == "invalid_effort"
    assert Exception.message(error) =~ "Claude"

    codex = %{label: "Codex", efforts: ~w(low medium high xhigh max ultra)}
    assert LaunchOptions.resolve(codex, @defaults, %{"effort" => "ultra"}).effort == "ultra"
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
          %{agent: "codex", skill: "plain", inputs: %{}},
          %{agent: "codex", skill: "my-skills:implement", inputs: %{linear_id: "TEST-1"}},
          %{
            agent: "codex",
            skill: "my-skills:bot-review",
            inputs: %{
              pr_url: "https://github.com/example/app/pull/1",
              reviewers: [%{github: "reviewer"}]
            }
          },
          %{
            agent: "codex",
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
