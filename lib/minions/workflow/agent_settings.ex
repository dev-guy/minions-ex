defmodule Minions.Workflow.AgentSettings do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "agent_settings"
    repo Minions.Repo
  end

  typescript do
    type_name "AgentSettings"
  end

  actions do
    defaults [:read, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true, allow_nil?: false

    attribute :model, :string,
      public?: true,
      allow_nil?: false,
      default: "gpt-5.6-sol",
      constraints: [match: ~r/^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,119}$/]

    attribute :effort, :string,
      public?: true,
      allow_nil?: false,
      default: "medium",
      constraints: [match: ~r/^(low|medium|high|xhigh|max|ultra)$/]

    # On the review_check row: the name of the skill PR health checks run
    # ("plugin:skill" or "skill"), whichever agent runs them. They need one.
    attribute :skill_path, :string, public?: true, allow_nil?: true

    # On the review_check row: the agent that runs PR health checks. Each agent's
    # model and effort come from its own profile (review_check, claude_review_check).
    attribute :harness, :string,
      public?: true,
      allow_nil?: true,
      constraints: [match: ~r/^(codex|claude)$/]
  end

  identities do
    identity :name, [:name]
  end
end
