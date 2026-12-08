defmodule Minions.Workflow.PromptSettings do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "prompt_settings"
    repo Minions.Repo
  end

  actions do
    defaults [:read, create: [:name, :prompt]]
  end

  attributes do
    attribute :name, :string, primary_key?: true, allow_nil?: false

    attribute :prompt, :string,
      allow_nil?: false,
      constraints: [trim?: true, allow_empty?: true, max_length: 10_000]
  end

  # Sessions get no shared instructions until someone saves a prompt.
  def current do
    case Minions.Workflow.Store.find(__MODULE__, name: "shared") do
      nil -> ""
      settings -> settings.prompt
    end
  end

  def save(prompt) do
    with {:ok, settings} <- upsert("shared", prompt) do
      {:ok, %{prompt: settings.prompt}}
    end
  end

  @pr_assessment "pr_assessment"

  @doc """
  The instructions the PR health check's agent follows to assess review feedback.
  A migration saves the built-in default; it is used too if the row is missing.
  """
  def pr_assessment do
    case Minions.Workflow.Store.find(__MODULE__, name: @pr_assessment) do
      %{prompt: prompt} when prompt != "" -> prompt
      _ -> pr_assessment_default()
    end
  end

  @doc "The built-in assessment prompt, shipped in priv/prompts/pr-assessment.md."
  def pr_assessment_default do
    :minions |> Application.app_dir("priv/prompts/pr-assessment.md") |> File.read!()
  end

  def save_pr_assessment(prompt) do
    with {:ok, settings} <- upsert(@pr_assessment, prompt) do
      {:ok, %{pr_assessment_prompt: settings.prompt}}
    end
  end

  defp upsert(name, prompt),
    do:
      Ash.create(__MODULE__, %{name: name, prompt: prompt},
        upsert?: true,
        upsert_fields: [:prompt]
      )
end
