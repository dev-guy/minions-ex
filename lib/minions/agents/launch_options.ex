defmodule Minions.Agents.LaunchOptions do
  @moduledoc "Validated per-run overrides of configured agent defaults."
  import Minions.Workflow.Store, only: [fail: 2]

  def resolve(defaults, params) do
    model = Map.get(params, "model", defaults.model)
    effort = Map.get(params, "effort", defaults.effort)
    yolo = Map.get(params, "yolo", false)
    fullscreen = Map.get(params, "fullscreen", Map.get(defaults, :fullscreen, false))

    unless is_binary(model) and Regex.match?(~r/^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,119}$/, model),
      do: fail("invalid_model", "Enter a valid model.")

    unless effort in ~w(low medium high xhigh max ultra),
      do: fail("invalid_effort", "Choose a supported reasoning effort.")

    unless is_boolean(yolo), do: fail("invalid_mode", "YOLO mode must be true or false.")

    unless is_boolean(fullscreen),
      do: fail("invalid_mode", "Fullscreen mode must be true or false.")

    %{model: model, effort: effort, yolo: yolo, fullscreen: fullscreen}
  end

  def guidance do
    case Minions.Workflow.PromptSettings.current() do
      "" -> ""
      prompt -> "Shared instructions (JSON string): " <> Jason.encode!(prompt)
    end
  end

  def additional_prompt(params) do
    case Map.get(params, "additional_prompt", "") do
      text when is_binary(text) ->
        if String.length(text) > 10_000,
          do:
            fail("invalid_prompt", "Additional instructions must be 10,000 characters or fewer.")

        String.trim(text)

      _ ->
        fail("invalid_prompt", "Additional instructions must be text.")
    end
  end

  def append_prompt(prompt, ""), do: prompt

  def append_prompt(prompt, text) do
    # Keep terminal submission on one line; JSON preserves newlines and quotes
    # without interpreting user text as terminal control sequences.
    String.trim_leading(
      prompt <> " Additional instructions (JSON string): " <> Jason.encode!(text)
    )
  end

  def permission_args(true), do: ["--dangerously-bypass-approvals-and-sandbox"]

  def permission_args(false),
    do: ["--sandbox", "workspace-write", "--ask-for-approval", "on-request"]
end
