defmodule Minions.Agents.SkillTemplateTest do
  use ExUnit.Case, async: true
  alias Minions.Agents.SkillTemplate

  test "inserts text, JSON, lists and sections" do
    values = %{
      "pr.url" => "https://example.test/pull/1",
      "reviewers" => ["a", "b"],
      "note" => "line one\n  line two",
      "count" => 3,
      "on" => true,
      "off" => false
    }

    assert SkillTemplate.render(
             ~S'{{#on}}On {{/on}}{{^off}}Off {{/off}}{"pr":{{pr.url|json}},"r":{{reviewers|json}}}',
             values
           ) == ~S|On Off {"pr":"https://example.test/pull/1","r":["a","b"]}|

    assert SkillTemplate.render("{{reviewers}} {{count}} {{note}} {{missing}}", values) ==
             "a b 3 line one line two"

    assert SkillTemplate.render("{{note|json}}", values) == ~S("line one\n  line two")
    assert SkillTemplate.render("x{{#reviewers}}!{{/reviewers}}{{#off}}?{{/off}}", values) == "x!"
    assert SkillTemplate.render("{{#empty}}hidden{{/empty}}", %{"empty" => []}) == ""
  end

  test "a literal brace next to a tag stays literal" do
    assert SkillTemplate.render("{{{#a}}x{{/a}}}", %{"a" => "1"}) == "{x}"
  end

  test "lists the names it references" do
    {:ok, nodes} = SkillTemplate.parse("{{a}} {{#b}}{{c|json}}{{/b}} {{a}}")
    assert SkillTemplate.names(nodes) == ["a", "b", "c"]
  end

  test "names may contain dashes" do
    {:ok, nodes} = SkillTemplate.parse("{{#base-branch}}{{base-branch|json}}{{/base-branch}}")
    assert SkillTemplate.names(nodes) == ["base-branch"]
    assert SkillTemplate.render("{{base-branch}}", %{"base-branch" => "main"}) == "main"
  end

  test "rejects malformed templates" do
    assert {:error, _} = SkillTemplate.parse("{{#a}}open")
    assert {:error, _} = SkillTemplate.parse("{{/a}}")
    assert {:error, _} = SkillTemplate.parse("{{#a}}{{/b}}")
    assert {:error, _} = SkillTemplate.parse("{{#a|json}}{{/a}}")
    assert {:error, _} = SkillTemplate.parse("{{ Bad }}")
  end

  test "filters transform values left to right" do
    values = %{
      "release.latest.tag" => "v1.2.3",
      "rc" => "1.3.0-rc.2",
      "tags" => ["v1.0.0", "nope"],
      "other" => "main"
    }

    assert SkillTemplate.render("{{release.latest.tag|bump_patch}}", values) == "v1.2.4"
    assert SkillTemplate.render("{{release.latest.tag|bump_minor}}", values) == "v1.3.0"
    assert SkillTemplate.render("{{release.latest.tag|bump_major}}", values) == "v2.0.0"
    assert SkillTemplate.render("{{release.latest.tag|strip_v|bump_patch}}", values) == "1.2.4"
    assert SkillTemplate.render("{{release.latest.tag|bump_patch|json}}", values) == ~S("v1.2.4")

    # A pre-release bumps to its own release first, as npm's semver does.
    assert SkillTemplate.render("{{rc|bump_patch}} {{rc|bump_minor}} {{rc|bump_major}}", values) ==
             "1.3.0 1.3.0 2.0.0"

    assert SkillTemplate.render("{{tags|bump_minor}}", values) == "v1.1.0"
    assert SkillTemplate.render("[{{other|bump_patch}}] [{{missing|strip_v}}]", values) == "[] []"
  end

  test "rejects unknown and misplaced filters" do
    assert {:error, "Unknown filter" <> _} = SkillTemplate.parse("{{a|upcase}}")
    assert {:error, "The json filter must come last."} = SkillTemplate.parse("{{a|json|strip_v}}")
    assert {:error, _} = SkillTemplate.parse("{{#a|strip_v}}{{/a}}")
  end
end
