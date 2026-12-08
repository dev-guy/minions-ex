defmodule Minions.Integrations.ReviewCheckRunTest do
  # Pins the exact assessment command lines for each harness.
  use Minions.DataCase, async: false
  alias Minions.Integrations.ReviewCheckRun, as: Run

  @url "https://github.com/example/app/pull/5235"
  @report %{actionable: false, text: "Nothing outstanding.", reviewers: []}

  setup do
    Application.put_env(:minions, :pr_evidence_command, fn "gh", args, _opts ->
      case args |> Enum.at(3) |> String.downcase() do
        "user" ->
          {Jason.encode!(%{login: "me"}), 0}

        "repos/example/app/pulls/5235" ->
          {Jason.encode!(%{
             number: 5235,
             html_url: @url,
             head: %{sha: "abc", ref: "PROJ-1"},
             user: %{login: "author"},
             commits: 0
           }), 0}

        _ ->
          {"[[]]", 0}
      end
    end)

    Application.put_env(:minions, :pr_health_command, fn "gh", args, _ ->
      result =
        cond do
          "repos/example/app/pulls/5235" in args ->
            %{mergeable: true, head: %{sha: "abc", ref: "PROJ-1"}}

          Enum.any?(args, &String.contains?(&1, "/check-runs?")) ->
            [%{check_runs: []}]

          true ->
            [%{statuses: []}]
        end

      {Jason.encode!(result), 0}
    end)

    owner = self()

    Application.put_env(:minions, :review_check_command, fn exe, args, opts ->
      send(owner, {:ran, exe, args, opts})

      case exe do
        "codex" ->
          path = Enum.at(args, Enum.find_index(args, &(&1 == "--output-last-message")) + 1)
          File.write!(path, Jason.encode!(@report))
          {"codex console", 0}

        "claude" ->
          {Jason.encode!(%{structured_output: @report}), 0}

        "agy" ->
          {Jason.encode!(%{status: "SUCCESS", structured_output: @report}), 0}
      end
    end)

    on_exit(fn ->
      for key <- [:pr_evidence_command, :pr_health_command, :review_check_command],
          do: Application.delete_env(:minions, key)
    end)
  end

  defp run(agent, yolo) do
    result =
      Run.run(@url, agent: agent, model: "m", effort: "high", yolo: yolo, instructions: "Assess.")

    assert result.text == "Nothing outstanding."
    assert_received {:ran, exe, args, opts}
    {exe, args, opts}
  end

  # The scratch directory is random; name it so the lists compare.
  defp normalize(args, opts) do
    scratch = opts[:cd] || Path.dirname(opts[:output_path])

    Enum.map(args, fn
      ^scratch -> "<scratch>"
      "/" <> _ = path -> String.replace(path, scratch, "<scratch>")
      arg -> arg
    end)
  end

  test "Codex runs read-only, or bypasses approvals under YOLO" do
    {"codex", args, opts} = run("codex", false)
    assert Path.basename(opts[:output_path]) == "agent-output.log"
    assert opts[:stderr_to_stdout] == true
    {prompt, args} = List.pop_at(args, -1)
    assert prompt =~ "Assess review feedback on #{@url}"

    assert normalize(args, opts) == [
             "exec",
             "--ignore-user-config",
             "--model",
             "m",
             "--config",
             ~s(model_reasoning_effort="high"),
             "--ephemeral",
             "--skip-git-repo-check",
             "--cd",
             "<scratch>",
             "--color",
             "never",
             "--output-schema",
             "<scratch>/result.schema.json",
             "--sandbox",
             "read-only",
             "--output-last-message",
             "<scratch>/last-message.json"
           ]

    {"codex", args, _} = run("codex", true)
    assert "--dangerously-bypass-approvals-and-sandbox" in args
    refute "--sandbox" in args
  end

  test "Claude runs in print mode with only Read, or skips permissions under YOLO" do
    {"claude", args, opts} = run("claude", false)
    assert Path.basename(opts[:output_path]) == "agent-output.log"
    assert opts[:stderr_to_stdout] == false
    assert opts[:cd]
    {schema, args} = List.pop_at(args, 7)
    assert %{"required" => ["actionable", "text", "reviewers"]} = Jason.decode!(schema)
    {prompt, args} = List.pop_at(args, -1)
    assert prompt =~ "Assess review feedback on #{@url}"

    assert args == [
             "--model",
             "m",
             "--effort",
             "high",
             "--output-format",
             "json",
             "--json-schema",
             "--no-session-persistence",
             "--strict-mcp-config",
             "--tools",
             "Read",
             "--allowedTools",
             "Read",
             "-p"
           ]

    {"claude", args, _} = run("claude", true)
    assert "--dangerously-skip-permissions" in args
    refute "--tools" in args
  end

  test "Antigravity runs in plan mode, or skips permissions under YOLO" do
    {"agy", args, opts} = run("antigravity", false)
    assert Path.basename(opts[:output_path]) == "agent-output.log"
    assert opts[:stderr_to_stdout] == false
    {prompt, args} = List.pop_at(args, -1)
    assert prompt =~ "Assess review feedback on #{@url}"

    assert normalize(args, opts) == [
             "--model",
             "m",
             "--effort",
             "high",
             "--output-format",
             "json",
             "--json-schema",
             "<scratch>/result.schema.json",
             "--mode",
             "plan",
             "-p"
           ]

    {"agy", args, _} = run("antigravity", true)
    assert "--dangerously-skip-permissions" in args
    refute "--mode" in args
  end

  describe "reading agy's print-mode result" do
    defp agy_message(output) do
      {:ok, check} =
        Minions.Agents.Harnesses.Antigravity.review_check(%{
          model: "m",
          effort: "high",
          yolo: false,
          schema: "schema.json",
          scratch: "/tmp",
          message_path: "/tmp/last-message.json"
        })

      check.message.(output)
    end

    defp fixture(name), do: File.read!("test/fixtures/agy_print/#{name}.json")

    test "the report is its structured_output" do
      assert %{
               "actionable" => true,
               "reviewers" => ["octo-reviewer"],
               "text" => "Unaccounted" <> _
             } =
               "success" |> fixture() |> agy_message() |> Jason.decode!()
    end

    test "anything else is passed on as it is, so the check retries and then fails" do
      assert agy_message(fixture("invalid_model")) == fixture("invalid_model")
      assert agy_message("not json") == "not json"
    end
  end

  test "a failed agy run reports its own error" do
    owner = self()

    Application.put_env(:minions, :review_check_command, fn exe, args, opts ->
      send(owner, {:ran, exe, args, opts})
      {File.read!("test/fixtures/agy_print/invalid_model.json"), 1}
    end)

    error =
      assert_raise Minions.Workflow.Error, ~r/agy failed \(exit 1\)/, fn ->
        Run.run(@url, agent: "antigravity", model: "m", effort: "high", instructions: "Assess.")
      end

    assert error.output =~ "invalid model selection"
  end
end
