defmodule Minions.Agents.HarnessAdapter do
  @moduledoc """
  How Minions runs one agent CLI. A `Harness` row holds the facts that differ by
  harness (executable, label, efforts, skill prefix); its adapter holds the behavior.
  """

  @type run :: map()
  @type harness :: map()

  @doc "The command that starts the agent, executable first."
  @callback argv(run, harness, cwd :: String.t(), hook_args :: [String.t()]) :: [String.t()]

  @doc "Whether the prompt is on the command line or typed once `ready?` sees the screen."
  @callback prompt_delivery() :: :argv | {:typed, ready? :: (String.t() -> boolean())}

  @doc "What a plain or skill run sends the agent as its first message."
  @callback invocation(run, harness) :: String.t()

  @doc "Whether a variable left by this CLI must not reach a new agent's environment."
  @callback scrubbed_env?(name :: String.t()) :: boolean()

  @callback capabilities() :: %{
              inline: boolean(),
              retry: boolean(),
              skills: boolean(),
              pr_assessment: boolean(),
              inbox: boolean()
            }

  @doc "The `provider` its notification hooks report."
  @callback notification_provider() :: String.t()

  @doc "The arguments and environment that give a launch the inbox hooks."
  @callback hook_launch(hooks :: map()) :: %{
              args: [String.t()],
              env: [{String.t(), String.t()}]
            }

  @doc """
  How the harness runs a read-only pull request assessment: the arguments before
  the prompt, the command options, and how to read the report from its output.
  The report must match the JSON schema at `schema`.
  """
  @callback review_check(%{
              model: String.t(),
              effort: String.t(),
              yolo: boolean(),
              schema: Path.t(),
              scratch: Path.t(),
              message_path: Path.t()
            }) ::
              {:ok,
               %{
                 args: [String.t()],
                 opts: keyword(),
                 message: (output :: String.t() -> String.t())
               }}
              | :unsupported

  @adapters %{
    "antigravity" => Minions.Agents.Harnesses.Antigravity,
    "claude" => Minions.Agents.Harnesses.Claude,
    "codex" => Minions.Agents.Harnesses.Codex
  }

  def adapter_keys, do: @adapters |> Map.keys() |> Enum.sort()
  def modules, do: Map.values(@adapters)

  def module!(adapter) do
    Map.get(@adapters, adapter) ||
      Minions.Workflow.Store.fail("unknown_harness", "No harness adapter named #{adapter}.")
  end
end
