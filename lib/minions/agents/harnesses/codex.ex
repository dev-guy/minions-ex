defmodule Minions.Agents.Harnesses.Codex do
  @moduledoc "Codex: the prompt is typed once its screen is ready, and hooks are config layers."
  @behaviour Minions.Agents.HarnessAdapter
  alias Minions.Agents.{Notifications, Runtime}

  @question_matcher "^request_user_input(_async)?$"

  @impl true
  def argv(run, harness, cwd, hook_args) do
    conversation = Map.get(run, :inputs, %{})["resume_conversation_id"]

    [Runtime.executable!(Runtime.agent_executable(harness.key))] ++
      if(conversation, do: ["resume"], else: []) ++
      if(Runtime.fullscreen?(run), do: [], else: ["--no-alt-screen"]) ++
      permission_args(Map.get(run, :yolo, false)) ++
      hook_args ++
      [
        "--model",
        run.model,
        "-c",
        ~s(model_reasoning_effort="#{run.effort}"),
        "--enable",
        "multi_agent",
        "-C",
        cwd
      ] ++ List.wrap(conversation)
  end

  defp permission_args(true), do: ["--dangerously-bypass-approvals-and-sandbox"]

  defp permission_args(false),
    do: ["--sandbox", "workspace-write", "--ask-for-approval", "on-request"]

  @impl true
  def prompt_delivery do
    {:typed,
     fn screen ->
       String.contains?(screen, "OpenAI Codex") and String.contains?(screen, "Ask Codex")
     end}
  end

  # A skill mention leads, and Codex reads the labeled instructions that follow it
  # as part of the message.
  @impl true
  def invocation(run, harness) do
    case {Runtime.plain?(run), Runtime.instructions(run)} do
      {true, text} -> text
      {false, ""} -> Runtime.skill_invocation(run, harness)
      {false, text} -> Runtime.skill_invocation(run, harness) <> " " <> text
    end
  end

  @impl true
  def scrubbed_env?(name), do: String.starts_with?(name, "CODEX_")

  @impl true
  def capabilities,
    do: %{inline: true, retry: true, skills: true, pr_assessment: true, inbox: true}

  @impl true
  def notification_provider, do: "codex"

  # A command-line config layer; hooks.json and config.toml hooks still load.
  @impl true
  def hook_launch(hooks) do
    args =
      for {event, hook_event, name} <- Notifications.hook_events(),
          arg <- [
            "-c",
            "hooks.#{event}=[{#{matcher(hook_event)}hooks=[{type=\"command\",command=#{toml_string(Notifications.hook_command(hooks, "codex", hook_event))},timeout=#{Notifications.hook_timeout_seconds()},statusMessage=#{toml_string(name)}}]}]"
          ],
          do: arg

    %{args: args, env: []}
  end

  # Read-only unless YOLO; the report is the last message, which Codex writes to
  # message_path, else its console output.
  @impl true
  def review_check(%{scratch: scratch, message_path: message_path} = check) do
    args =
      [
        "exec",
        "--ignore-user-config",
        "--model",
        check.model,
        "--config",
        "model_reasoning_effort=#{Jason.encode!(check.effort)}",
        "--ephemeral",
        "--skip-git-repo-check",
        "--cd",
        scratch,
        "--color",
        "never",
        "--output-schema",
        check.schema
      ] ++
        if(check.yolo,
          do: ["--dangerously-bypass-approvals-and-sandbox"],
          else: ["--sandbox", "read-only"]
        ) ++ ["--output-last-message", message_path]

    message = fn output ->
      case File.read(message_path) do
        {:ok, message} -> message
        _ -> output
      end
    end

    {:ok, %{args: args, opts: [stderr_to_stdout: true], message: message}}
  end

  defp matcher("question"), do: "matcher=#{toml_string(@question_matcher)},"
  defp matcher(_hook_event), do: ""

  defp toml_string(value),
    do:
      ~s(") <> (value |> String.replace("\\", "\\\\") |> String.replace(~s("), ~s(\\"))) <> ~s(")
end
