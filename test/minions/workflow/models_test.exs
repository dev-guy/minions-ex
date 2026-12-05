defmodule Minions.Workflow.ModelsTest do
  use Minions.DataCase, async: false
  alias Minions.Workflow.{Actions, Model, ModelVendor, Store}

  defp vendor_of(name) do
    model = Store.find(Model, name: name)
    model && Store.get(ModelVendor, model.vendor_id).name
  end

  test "vendors are seeded with the harness defaults" do
    assert Store.find(ModelVendor, name: "OpenAI")
    assert Store.find(ModelVendor, name: "Anthropic")
    assert vendor_of("gpt-6.1-sol") == "OpenAI"
    assert vendor_of("claude-opus-5-5") == "Anthropic"
  end

  test "configuring a profile remembers its model under the harness vendor" do
    Minions.SampleSkills.import!([
      Minions.SampleSkills.bot_review(),
      Minions.SampleSkills.implement()
    ])

    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               profile: "bot_review",
               model: "gpt-new",
               effort: "high"
             })

    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               profile: "claude_implement",
               model: "claude-new",
               effort: "high"
             })

    assert vendor_of("gpt-new") == "OpenAI"
    assert vendor_of("claude-new") == "Anthropic"

    # Saving again neither duplicates nor moves the model.
    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               profile: "claude",
               model: "gpt-new",
               effort: "low"
             })

    assert vendor_of("gpt-new") == "OpenAI"
  end

  test "an invalid model is not remembered" do
    assert {:error, _} =
             Actions.run(:configure_review_agent, %{model: "bad model", effort: "low"})

    refute Store.find(Model, name: "bad model")
  end

  test "models can be added and removed but names stay unique" do
    vendor = Store.find(ModelVendor, name: "Anthropic")
    assert {:ok, model} = Ash.create(Model, %{name: " claude-x ", vendor_id: vendor.id})
    assert model.name == "claude-x"
    assert {:error, _} = Ash.create(Model, %{name: "claude-x", vendor_id: vendor.id})
    assert :ok = Ash.destroy(model)
    refute Store.find(Model, name: "claude-x")
  end
end
