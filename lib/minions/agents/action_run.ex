defmodule Minions.Agents.ActionRun do
  use Ash.Resource, otp_app: :minions, domain: Minions.Workflow, data_layer: AshPostgres.DataLayer

  postgres do
    table "action_runs"
    repo Minions.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true

      accept [
        :session_id,
        :skill,
        :agent,
        :status,
        :inputs,
        :yolo,
        :fullscreen,
        :model,
        :effort,
        :error,
        :finished_at
      ]
    end

    update :update do
      primary? true
      accept [:status, :model, :effort, :inputs, :error, :finished_at]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :skill, :string, allow_nil?: false

    attribute :agent, :string,
      allow_nil?: false,
      default: "codex",
      constraints: [match: ~r/^(codex|claude)$/]

    attribute :status, :string,
      allow_nil?: false,
      default: "starting",
      constraints: [match: ~r/^(starting|resetting|running|exited|failed|interrupted|stopped)$/]

    attribute :inputs, :map, allow_nil?: false
    attribute :yolo, :boolean, allow_nil?: false, default: false
    attribute :fullscreen, :boolean, allow_nil?: false, default: false
    attribute :model, :string, allow_nil?: false
    attribute :effort, :string, allow_nil?: false
    attribute :error, :string
    attribute :finished_at, :utc_datetime_usec
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :session, Minions.Agents.Session, allow_nil?: false
  end
end
