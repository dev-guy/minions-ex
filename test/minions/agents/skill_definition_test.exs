defmodule Minions.Agents.SkillDefinitionTest do
  use Minions.DataCase, async: true
  alias Minions.Agents.SkillDefinition

  defp create(attrs) do
    Ash.create(
      SkillDefinition,
      Map.merge(%{key: "demo", label: "Demo", skill: "demo:skill", template: ""}, attrs)
    )
  end

  defp field(attrs), do: Map.merge(%{name: "a", label: "A", kind: :text}, attrs)

  test "a fresh database has no skills" do
    assert Ash.read!(SkillDefinition) == []
  end

  test "saves a skill whose template uses its fields and the workspace" do
    assert {:ok, skill} =
             create(%{
               fields: [
                 field(%{name: "on", kind: :boolean}),
                 field(%{name: "n", kind: :integer, min: 1, max: 3, show_if: "on"})
               ],
               template: "{{ticket.identifier}}{{#on}} n={{n}}{{/on}}",
               requires: [:ticket]
             })

    assert [%{kind: :boolean}, %{kind: :integer, show_if: "on"}] = skill.fields
    assert "demo" in SkillDefinition.profile_names()
    assert "claude_demo" in SkillDefinition.profile_names()
  end

  test "saves choice fields that read options from the checkout, and release defaults" do
    assert {:ok, skill} =
             create(%{
               fields: [
                 field(%{
                   name: "release",
                   kind: :select,
                   options_from: :releases,
                   default: "{{release.latest.tag}}"
                 }),
                 field(%{name: "next", default: "{{release.latest.tag|bump_minor}}"})
               ],
               template: "{{release}} {{next}} {{git.tag|strip_v}}"
             })

    assert [%{options_from: :releases, options: []}, %{options_from: nil}] = skill.fields
  end

  test "saves sample prompts as rich-text documents" do
    prompt = ~s({"ops":[{"insert":"Hi","attributes":{"bold":true}},{"insert":"\\n"}]})
    assert {:ok, %{sample_prompts: [^prompt]}} = create(%{sample_prompts: [prompt]})
  end

  test "rejects definitions whose fields and template disagree" do
    for attrs <- [
          %{template: "{{nope}}"},
          %{template: "{{#a}}"},
          %{fields: [field(%{}), field(%{})]},
          %{fields: [field(%{name: "branch"})]},
          %{fields: [field(%{kind: :select})]},
          %{fields: [field(%{kind: :pattern})]},
          %{fields: [field(%{kind: :pattern, pattern: "("})]},
          %{fields: [field(%{kind: :integer, min: 5, max: 1})]},
          %{fields: [field(%{show_if: "a"})]},
          %{fields: [field(%{show_if: "missing"})]},
          %{fields: [field(%{default: "{{a}}"})]},
          %{fields: [field(%{default: "{{release.latest.tag|nope}}"})]},
          %{fields: [field(%{options_from: :releases})]},
          %{
            fields: [
              field(%{kind: :select, options_from: :tags, options: [%{value: "x", label: "x"}]})
            ]
          },
          %{fields: [field(%{kind: :select, options_from: :elsewhere})]},
          %{sample_prompts: ["plain text"]},
          %{sample_prompts: [~s({"ops":[]})]},
          %{key: "claude_demo"},
          %{key: "codex"}
        ] do
      assert {:error, %Ash.Error.Invalid{}} = create(attrs), inspect(attrs)
    end
  end
end
