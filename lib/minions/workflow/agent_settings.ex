defmodule Minions.Workflow.AgentSettings do
  @moduledoc """
  The model and effort one harness uses for one profile: `plain` sessions,
  `review_check` (pull request assessment) or a skill's key. A profile without a
  row uses the harness's plain row, then the harness's defaults
  (`Minions.Agents.Profiles.resolve/2`).
  """
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "agent_settings"
    repo Minions.Repo

    references do
      reference :harness, on_delete: :delete
    end
  end

  typescript do
    type_name "AgentSettings"
  end

  actions do
    defaults [:read, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id

    attribute :profile, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[a-z][a-z0-9_-]{0,39}$/]

    attribute :model, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,119}$/]

    # Any effort word; the harness's list says which it accepts.
    attribute :effort, :string,
      public?: true,
      allow_nil?: false,
      default: "medium",
      constraints: [match: ~r/^[a-z][a-z0-9_-]{0,19}$/]
  end

  relationships do
    belongs_to :harness, Minions.Agents.Harness, public?: true, allow_nil?: false
  end

  identities do
    identity :harness_profile, [:harness_id, :profile]
  end
end
