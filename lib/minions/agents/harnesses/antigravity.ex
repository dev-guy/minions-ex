defmodule Minions.Agents.Harnesses.Antigravity do
  @moduledoc """
  Google's Antigravity CLI, `agy`. Its harness key is `antigravity`; its command is the
  row's executable. It takes its first prompt with `-i`, which keeps the session
  interactive (`-p` is headless, which PR assessment uses). It reads hooks only from files (`Minions.Agents.AntigravityHooks`), so launches
  pass none; the launch ID in their environment reaches the hooks.
  """
  @behaviour Minions.Agents.HarnessAdapter
  alias Minions.Agents.Runtime

  @impl true
  def argv(run, harness, _cwd, _hook_args) do
    [Runtime.executable!(Runtime.agent_executable(harness.key))] ++
      ["--model", run.model, "--effort", run.effort] ++
      if(Map.get(run, :yolo, false), do: ["--dangerously-skip-permissions"], else: []) ++
      case {Map.get(run, :inputs, %{})["resume_conversation_id"], invocation(run, harness)} do
        {nil, ""} -> []
        {nil, prompt} -> ["-i", prompt]
        {id, _} -> ["--conversation", id]
      end
  end

  @impl true
  def prompt_delivery, do: :argv

  # A slash command takes the rest of its line as the skill's arguments, and agy has
  # no system-prompt flag, so the instructions follow on the next line, where agy
  # still reads them but the skill doesn't.
  @impl true
  def invocation(run, harness) do
    case {Runtime.plain?(run), Runtime.instructions(run)} do
      {true, text} -> text
      {false, ""} -> Runtime.skill_invocation(run, harness)
      {false, text} -> Runtime.skill_invocation(run, harness) <> "\n" <> text
    end
  end

  # agy hands its tools ANTIGRAVITY_* (its session, language server and CSRF token)
  # and its wrapper's AGY_CLI_* settings; a new agent must not reuse them.
  @impl true
  def scrubbed_env?(name),
    do: String.starts_with?(name, "ANTIGRAVITY_") or String.starts_with?(name, "AGY_CLI_")

  # Its inbox hooks are a file the user connects in Settings, not launch arguments.
  @impl true
  def capabilities do
    %{
      inline: false,
      retry: false,
      skills: true,
      pr_assessment: true,
      inbox: Minions.Agents.AntigravityHooks.installed?()
    }
  end

  @impl true
  def notification_provider, do: "antigravity"

  @impl true
  def hook_launch(_hooks), do: %{args: [], env: []}

  # Print mode from the scratch directory, which holds the evidence. Print mode
  # runs tools as the user's own permission settings allow, so without YOLO plan
  # mode keeps it read-only: it reads files and denies edits and commands. The
  # report is the JSON result's structured_output; a failure prints the JSON
  # result too, with an error, so stdout alone is read.
  @impl true
  def review_check(check) do
    args =
      [
        "--model",
        check.model,
        "--effort",
        check.effort,
        "--output-format",
        "json",
        "--json-schema",
        check.schema
      ] ++
        if(check.yolo, do: ["--dangerously-skip-permissions"], else: ["--mode", "plan"]) ++
        ["-p"]

    message = fn output ->
      case Jason.decode(output) do
        {:ok, %{"structured_output" => report}} when is_map(report) -> Jason.encode!(report)
        _ -> output
      end
    end

    {:ok, %{args: args, opts: [cd: check.scratch, stderr_to_stdout: false], message: message}}
  end
end
