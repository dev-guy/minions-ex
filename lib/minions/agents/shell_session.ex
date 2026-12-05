defmodule Minions.Agents.ShellSession do
  use Ash.Resource, otp_app: :minions, domain: Minions.Workflow, data_layer: AshPostgres.DataLayer

  postgres do
    table "shell_sessions"
    repo Minions.Repo
  end

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept [:name, :tmux_name, :directory_id, :owner_id, :color]
    end

    update :update do
      primary? true
      accept [:closed_at, :name, :color]
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string,
      allow_nil?: false,
      constraints: [trim?: true, min_length: 1, max_length: 80]

    attribute :tmux_name, :string, allow_nil?: false

    attribute :color, :string, constraints: [match: ~r/^#[0-9a-f]{6}$/]

    attribute :closed_at, :utc_datetime_usec
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :directory, Minions.Workflow.WorkingDirectory, allow_nil?: false
    belongs_to :owner, Minions.Accounts.User, allow_nil?: false
  end
end
