defmodule Minions.Agents.SkillDefinition do
  @moduledoc """
  A skill action users launch from a workspace: the skill command, its form fields,
  the template that turns field values into the skill's arguments, and what the
  workspace must have before it starts. Its key also names its model profile.
  """
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  @fields [
    :key,
    :label,
    :description,
    :skill,
    :template,
    :fields,
    :requires,
    :branch_not,
    :sample_prompts,
    :position,
    :enabled
  ]

  postgres do
    table "skill_definitions"
    repo Minions.Repo
  end

  typescript do
    type_name "SkillDefinition"
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      prepare build(sort: [position: :asc, label: :asc])
    end

    create :create do
      primary? true
      accept @fields
    end

    update :update do
      primary? true
      require_atomic? false
      accept @fields
    end
  end

  validations do
    validate Minions.Agents.SkillDefinitionValidation
  end

  attributes do
    uuid_primary_key :id

    attribute :key, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[a-z][a-z0-9_-]{0,39}$/]

    attribute :label, :string, public?: true, allow_nil?: false, constraints: [max_length: 80]

    attribute :description, :string,
      public?: true,
      allow_nil?: false,
      default: "",
      constraints: [allow_empty?: true, max_length: 2000]

    attribute :skill, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[A-Za-z0-9][A-Za-z0-9._:\/-]{0,119}$/]

    attribute :template, :string,
      public?: true,
      allow_nil?: false,
      default: "",
      constraints: [allow_empty?: true, max_length: 10_000]

    attribute :fields, {:array, Minions.Agents.SkillField},
      public?: true,
      allow_nil?: false,
      default: []

    attribute :requires, {:array, :atom},
      public?: true,
      allow_nil?: false,
      default: [],
      constraints: [items: [one_of: [:pr, :ticket]]]

    attribute :branch_not, {:array, :string},
      public?: true,
      allow_nil?: false,
      default: [],
      constraints: [items: [max_length: 200]]

    # Quill Delta JSON documents; the launch form adds their plain text to the
    # additional instructions.
    attribute :sample_prompts, {:array, :string},
      public?: true,
      allow_nil?: false,
      default: [],
      constraints: [max_length: 50, items: [max_length: 50_000]]

    attribute :position, :integer, public?: true, allow_nil?: false, default: 0
    attribute :enabled, :boolean, public?: true, allow_nil?: false, default: true
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  identities do
    identity :key, [:key]
  end

  def by_key!(key) when is_binary(key) do
    Minions.Workflow.Store.find(__MODULE__, key: key) ||
      Minions.Workflow.Store.fail("unknown_skill", "This skill no longer exists.")
  end

  def by_key!(_), do: Minions.Workflow.Store.fail("unknown_skill", "Choose a skill.")

  @doc "Model profile names of every skill, for Codex and for Claude."
  def profile_names do
    for %{key: key} <- Ash.read!(__MODULE__), name <- [key, "claude_" <> key], do: name
  end
end
