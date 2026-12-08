defmodule Minions.Agents.Profiles do
  @moduledoc """
  A harness's model and effort for a profile: `plain`, `review_check` or a skill's
  key. The profile's own row wins, then the harness's plain row, then the
  harness's defaults, so every value has one source.
  """
  import Minions.Workflow.Store, only: [find: 2]
  alias Minions.Workflow.AgentSettings

  def resolve(harness, profile) do
    settings =
      find(AgentSettings, harness_id: harness.id, profile: profile) ||
        (profile != "plain" && find(AgentSettings, harness_id: harness.id, profile: "plain"))

    if settings,
      do: %{model: settings.model, effort: settings.effort},
      else: %{model: harness.default_model, effort: harness.default_effort}
  end

  @doc "Saves a profile's model and effort."
  def save!(harness, profile, model, effort) do
    Minions.Workflow.Store.upsert(AgentSettings, [harness_id: harness.id, profile: profile], %{
      harness_id: harness.id,
      profile: profile,
      model: model,
      effort: effort
    })
  end
end
