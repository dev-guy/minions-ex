defmodule Minions.Workflow.ReviewCheckSettings do
  @moduledoc """
  Which harness runs pull request assessments, and the skill they run. One row,
  named `default`. The model and effort are that harness's `review_check` profile.
  """
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "review_check_settings"
    repo Minions.Repo
  end

  typescript do
    type_name "ReviewCheckSettings"
  end

  actions do
    defaults [:read, create: :*, update: :*]
  end

  attributes do
    attribute :name, :string, primary_key?: true, allow_nil?: false, default: "default"

    # A harness key.
    attribute :harness, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[a-z][a-z0-9_-]{0,39}$/]

    # The skill assessments run ("plugin:skill" or "skill"), whichever harness runs them.
    attribute :skill_path, :string, public?: true, allow_nil?: true
  end

  @doc "The settings row; a migration creates it."
  def current do
    Minions.Workflow.Store.find(__MODULE__, name: "default") ||
      Minions.Workflow.Store.fail(
        "unknown_harness",
        "Choose a harness for pull request assessments."
      )
  end
end
