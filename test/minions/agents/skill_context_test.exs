defmodule Minions.Agents.SkillContextTest do
  # Swaps the GitHub command through application config.
  use ExUnit.Case, async: false
  alias Minions.Agents.{SkillContext, SkillField, SkillSources}
  alias Minions.Workflow.Error

  @release ~S({"tag_name":"v1.4.0","name":"Spring","html_url":"https://github.com/o/r/releases/tag/v1.4.0"})
  @releases ~S([
    {"tag_name":"v2.0.0-rc.1","name":"","draft":false,"prerelease":true},
    {"tag_name":"v1.5.0","name":"draft","draft":true,"prerelease":false},
    {"tag_name":"v1.4.0","name":"Spring","draft":false,"prerelease":false}
  ])

  setup do
    on_exit(fn -> Application.delete_env(:minions, :skill_sources_command) end)
    path = Path.join(System.tmp_dir!(), "skill-context-#{System.unique_integer([:positive])}")
    File.mkdir_p!(path)
    on_exit(fn -> File.rm_rf!(path) end)

    git = fn args -> {_, 0} = System.cmd("git", ["-C", path | args], stderr_to_stdout: true) end
    git.(["init", "--quiet", "--initial-branch", "main"])
    git.(["-c", "user.name=t", "-c", "user.email=t@t", "commit", "--allow-empty", "-qm", "one"])
    git.(["tag", "v0.9.0"])
    git.(["update-ref", "refs/remotes/origin/feature-a", "HEAD"])
    git.(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/feature-a"])

    {:ok, context: %{"repository" => "o/r", "directory.path" => path, "branch" => "main"}}
  end

  defp gh(responses) do
    test = self()

    Application.put_env(:minions, :skill_sources_command, fn "gh", args, _opts ->
      send(test, {:gh, args})
      endpoint = List.last(args)

      Enum.find_value(responses, {"HTTP 500", 1}, fn {prefix, response} ->
        if String.starts_with?(endpoint, prefix), do: response
      end)
    end)
  end

  defp definition(template, fields \\ []) do
    %{
      template: template,
      fields:
        Enum.map(fields, &struct!(SkillField, Map.merge(%{label: &1.name, options: []}, &1)))
    }
  end

  test "resolves only the values and options a skill reads", %{context: context} do
    gh([{"repos/o/r/releases/latest", {@release, 0}}, {"repos/o/r/releases?", {@releases, 0}}])

    {resolved, options, []} =
      SkillContext.prepare(
        definition("{{release.latest.tag|bump_patch}} {{git.tag}}", [
          %{name: "release", kind: :select, options_from: :releases},
          %{name: "tag", kind: :select, options_from: :tags},
          %{name: "merge", kind: :multiselect, options_from: :branches},
          %{name: "title", kind: :text, default: "{{release.latest.name}}"}
        ]),
        context
      )

    assert resolved["release.latest.tag"] == "v1.4.0"
    assert resolved["release.latest.name"] == "Spring"
    assert resolved["git.tag"] == "v0.9.0"

    assert options == %{
             "release" => [
               %{value: "v2.0.0-rc.1", label: "v2.0.0-rc.1 (pre-release)"},
               %{value: "v1.4.0", label: "v1.4.0 — Spring"}
             ],
             "tag" => [%{value: "v0.9.0", label: "v0.9.0"}],
             "merge" => [%{value: "feature-a", label: "feature-a"}]
           }

    # One read of the latest release serves all three release values.
    assert_received {:gh, [_, _, _, "repos/o/r/releases/latest"]}
    refute_received {:gh, [_, _, _, "repos/o/r/releases/latest"]}
    assert_received {:gh, [_, _, _, "repos/o/r/releases?per_page=30"]}

    {plain, %{}, []} = SkillContext.prepare(definition("{{branch}}"), context)
    assert plain == context
    refute_received {:gh, _}
  end

  test "a repository without releases resolves to nil", %{context: context} do
    gh([{"repos/o/r/releases/latest", {"gh: Not Found (HTTP 404)", 1}}])

    {resolved, _, []} =
      SkillContext.prepare(definition("{{release.latest.tag}}"), context, strict: true)

    assert resolved["release.latest.tag"] == nil
  end

  test "GitHub failures warn on the form and stop a start that inserts them",
       %{context: context} do
    gh([])

    lenient = definition("", [%{name: "tag", kind: :text, default: "{{release.latest.tag}}"}])
    {resolved, _, [warning]} = SkillContext.prepare(lenient, context, strict: true)
    assert resolved["release.latest.tag"] == nil
    assert warning =~ "gh auth status"

    {_, %{"r" => nil}, [_]} =
      SkillContext.prepare(
        definition("", [%{name: "r", kind: :select, options_from: :releases}]),
        context
      )

    assert_raise Error, ~r/gh auth status/, fn ->
      SkillContext.prepare(definition("{{release.latest.tag}}"), context, strict: true)
    end

    assert_raise Error, fn -> SkillContext.resolve!(context, ["release.latest.url"]) end
  end

  test "a checkout without tags has no git.tag", %{context: context} do
    System.cmd("git", ["-C", context["directory.path"], "tag", "-d", "v0.9.0"])
    assert SkillSources.nearest_tag(context["directory.path"]) == {:ok, nil}
  end
end
