defmodule Minions.Repo.Migrations.SeedPrAssessmentPrompt do
  @moduledoc """
  Saves the built-in Pull Request Assessment prompt, which replaces the check-pr skill
  for PR health checks. Users edit it under Settings → Prompts. An existing saved
  prompt is left alone.
  """
  use Ecto.Migration

  def up do
    prompt =
      :minions
      |> Application.app_dir("priv/prompts/pr-assessment.md")
      |> File.read!()
      |> String.trim()

    repo().query!(
      "INSERT INTO prompt_settings (name, prompt) VALUES ($1, $2) ON CONFLICT (name) DO NOTHING",
      ["pr_assessment", prompt]
    )
  end

  def down do
    repo().query!("DELETE FROM prompt_settings WHERE name = $1", ["pr_assessment"])
  end
end
