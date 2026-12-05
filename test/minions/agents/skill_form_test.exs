defmodule Minions.Agents.SkillFormTest do
  use ExUnit.Case, async: true
  alias Minions.Agents.{SkillField, SkillForm, SkillOption}
  alias Minions.Workflow.Error

  defp field(name, kind, attrs \\ %{}) do
    struct!(SkillField, Map.merge(%{name: name, label: name, kind: kind, options: []}, attrs))
  end

  defp definition(fields), do: %{fields: fields}

  defp options(values), do: Enum.map(values, &%SkillOption{value: &1, label: &1})

  test "casts each kind" do
    definition =
      definition([
        field("flag", :boolean),
        field("one", :select, %{options: options(~w(a b))}),
        field("many", :multiselect, %{options: options(~w(a b c))}),
        field("count", :integer, %{min: 1, max: 5}),
        field("text", :text),
        field("code", :pattern, %{pattern: "[A-Z]+-\\d+"})
      ])

    assert SkillForm.validate!(
             definition,
             %{
               "flag" => true,
               "one" => "b",
               "many" => ["c", "a", "a"],
               "count" => "4",
               "text" => "  hi  ",
               "code" => "PROJ-1"
             },
             %{}
           ) == %{
             "flag" => true,
             "one" => "b",
             "many" => ["a", "c"],
             "count" => 4,
             "text" => "hi",
             "code" => "PROJ-1"
           }

    for {name, value} <- [
          {"flag", "yes"},
          {"one", "z"},
          {"many", ["z"]},
          {"count", 6},
          {"count", "1.5"},
          {"text", "two\nlines"},
          {"code", "PROJ-1 extra"}
        ] do
      assert_raise Error, fn -> SkillForm.validate!(definition, %{name => value}, %{}) end
    end
  end

  test "required fields, defaults from context and hidden fields" do
    definition =
      definition([
        field("skip", :boolean),
        field("ticket", :text, %{required: true, default: "{{ticket.identifier}}"}),
        field("who", :multiselect, %{
          required: true,
          show_if: "!skip",
          options: options(~w(a))
        })
      ])

    context = %{"ticket.identifier" => "PROJ-9"}

    assert SkillForm.defaults(definition, context) == %{
             "skip" => false,
             "ticket" => "PROJ-9",
             "who" => []
           }

    assert_raise Error, ~r/who is required/, fn ->
      SkillForm.validate!(definition, %{}, context)
    end

    assert SkillForm.validate!(definition, %{"skip" => true, "who" => ["stale"]}, context) == %{
             "skip" => true,
             "ticket" => "PROJ-9",
             "who" => nil
           }

    assert_raise Error, ~r/ticket is required/, fn ->
      SkillForm.validate!(definition, %{"skip" => true, "ticket" => " "}, context)
    end
  end

  test "choice fields that read options from the checkout validate against them" do
    definition =
      definition([
        field("release", :select, %{required: true, options_from: :releases}),
        field("branches", :multiselect, %{options_from: :branches})
      ])

    options = %{
      "release" => [%{value: "v2.0.0", label: "v2.0.0"}, %{value: "v1.0.0", label: "v1.0.0"}],
      "branches" => [%{value: "a", label: "a"}, %{value: "b", label: "b"}]
    }

    assert SkillForm.validate!(
             definition,
             %{"release" => "v1.0.0", "branches" => ["b", "a"]},
             %{},
             options
           ) == %{"release" => "v1.0.0", "branches" => ["a", "b"]}

    assert_raise Error, ~r/no such option/, fn ->
      SkillForm.validate!(definition, %{"release" => "v9"}, %{}, options)
    end

    assert_raise Error, ~r/options could not be loaded/, fn ->
      SkillForm.validate!(definition, %{"release" => "v1.0.0"}, %{}, %{"release" => nil})
    end

    # An empty optional field does not need its options.
    assert SkillForm.validate!(
             definition,
             %{"release" => "v1.0.0", "branches" => []},
             %{},
             Map.put(options, "branches", nil)
           ) == %{"release" => "v1.0.0", "branches" => []}
  end
end
