defmodule Minions.Agents.SkillTransferTest do
  use Minions.DataCase, async: true
  alias Minions.Agents.{Actions, SkillDefinition, SkillTransfer}

  setup do
    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "skills@example.test"})
    %{owner: owner}
  end

  defp keys, do: SkillDefinition |> Ash.read!(action: :list) |> Enum.map(& &1.key)
  defp skill(key), do: Minions.Workflow.Store.find(SkillDefinition, key: key)

  defp document(skills),
    do: Jason.encode!(%{"format" => "minions-skills", "version" => 1, "skills" => skills})

  # Two skills covering a template, fields, requirements and the enabled flag.
  defp samples do
    document([
      %{
        "key" => "implement",
        "label" => "Implement ticket",
        "description" => "Implements the ticket on its branch.",
        "skill" => "x:implement",
        "template" => "{{ticket.identifier}}",
        "requires" => ["ticket"],
        "branch_not" => ["main"],
        "enabled" => true
      },
      %{
        "key" => "review",
        "label" => "Request review",
        "skill" => "x:review",
        "template" =>
          "{{{#channel}}\"channel\":{{channel|json}},{{/channel}}\"reviewers\":{{reviewers|json}}}",
        "fields" => [
          %{
            "name" => "reviewers",
            "label" => "Who should review?",
            "kind" => "multiselect",
            "required" => true,
            "options" => [
              %{"value" => "alice-dev", "label" => "Alice"},
              %{"value" => "bob-example", "label" => "Bob"}
            ]
          },
          %{"name" => "channel", "label" => "Channel", "kind" => "text"}
        ],
        "enabled" => false
      }
    ])
  end

  test "exporting and importing round-trips every setting" do
    SkillTransfer.import!(samples(), [])
    all = keys()
    exported = all |> SkillTransfer.export() |> Jason.encode!(pretty: true)

    assert %{"skills" => [%{"requires" => ["ticket"]}, %{"enabled" => false}]} =
             Jason.decode!(exported)

    Enum.each(Ash.read!(SkillDefinition), &Ash.destroy!/1)
    assert %{created: ^all, updated: [], skipped: []} = SkillTransfer.import!(exported, [])
    assert keys() == all
    assert all |> SkillTransfer.export() |> Jason.encode!(pretty: true) == exported
  end

  test "exports only the chosen skills", %{owner: owner} do
    SkillTransfer.import!(samples(), [])

    assert {:ok, %{json: json}} =
             Actions.run("export_skills", %{"keys" => ["review", "implement"]}, owner)

    assert %{"format" => "minions-skills", "version" => 1, "skills" => skills} =
             Jason.decode!(json)

    assert Enum.map(skills, & &1["key"]) == ["implement", "review"]
    refute Map.has_key?(hd(skills), "id")
    refute Map.has_key?(hd(skills), "position")

    for keys <- [[], ["missing"], nil] do
      assert {:error, _} = Actions.run("export_skills", %{"keys" => keys}, owner)
    end
  end

  test "inspecting an import reports which skills already exist", %{owner: owner} do
    Ash.create!(SkillDefinition, %{key: "implement", label: "Mine", skill: "me:implement"})

    assert {:ok, %{skills: skills}} =
             Actions.run("inspect_skill_import", %{"json" => samples()}, owner)

    assert %{key: "implement", label: "Implement ticket", exists: true} in skills
    assert %{key: "review", label: "Request review", exists: false} in skills
    assert keys() == ["implement"]
  end

  test "an import overwrites only the existing skills the user chose", %{owner: owner} do
    Ash.create!(SkillDefinition, %{key: "keep", label: "Keep", skill: "me:keep", position: 4})

    Ash.create!(SkillDefinition, %{
      key: "replace",
      label: "Old",
      skill: "me:old",
      template: "old",
      position: 7
    })

    json =
      document([
        %{"key" => "keep", "label" => "Changed", "skill" => "x:keep"},
        %{"key" => "replace", "label" => "New", "skill" => "x:new"},
        %{"key" => "added", "label" => "Added", "skill" => "x:added", "enabled" => false}
      ])

    assert {:ok, %{created: ["added"], updated: ["replace"], skipped: ["keep"]}} =
             Actions.run("import_skills", %{"json" => json, "overwrite" => ["replace"]}, owner)

    assert %{label: "Keep", skill: "me:keep"} = skill("keep")
    # Settings the file leaves out return to their defaults; the list order stays.
    assert %{label: "New", skill: "x:new", template: "", position: 7} = skill("replace")
    assert %{enabled: false, position: 8} = skill("added")
  end

  test "an invalid skill rejects the whole import and names the skill", %{owner: owner} do
    json =
      document([
        %{"key" => "good", "label" => "Good", "skill" => "x:good"},
        %{"key" => "bad", "label" => "Bad", "skill" => "x:bad", "template" => "{{nope}}"}
      ])

    assert {:error, %{code: "invalid_skill", detail: "Skill bad is invalid: " <> _}} =
             Actions.run("import_skills", %{"json" => json}, owner)

    assert keys() == []
  end

  test "rejects files that are not skills exports", %{owner: owner} do
    for json <- [
          "not json",
          ~s({"skills": []}),
          document([]),
          ~s({"format": "minions-skills", "version": 2, "skills": [{"key": "a"}]}),
          document([%{"label" => "No key"}]),
          document([%{"key" => "a", "label" => "A", "skill" => "x:a", "id" => "1"}]),
          document([
            %{"key" => "a", "label" => "A", "skill" => "x:a"},
            %{"key" => "a", "label" => "A", "skill" => "x:a"}
          ]),
          nil
        ] do
      assert {:error, %{code: "invalid_import"}} =
               Actions.run("import_skills", %{"json" => json}, owner),
             inspect(json)
    end

    assert {:error, %{code: "invalid_import"}} =
             Actions.run("import_skills", %{"json" => document([]), "overwrite" => "all"}, owner)
  end
end
