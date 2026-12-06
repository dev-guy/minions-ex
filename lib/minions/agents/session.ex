defmodule Minions.Agents.Session do
  use Ash.Resource, otp_app: :minions, domain: Minions.Workflow, data_layer: AshPostgres.DataLayer

  postgres do
    table "agent_sessions"
    repo Minions.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:tmux_name, :reservation_id, :directory_id, :owner_id, :color, :launch_id]

      change fn changeset, _context ->
        case Ash.Changeset.get_attribute(changeset, :reservation_id) do
          nil ->
            changeset

          id ->
            reservation = Ash.get!(Minions.Workflow.Reservation, id)

            Ash.Changeset.force_change_attribute(
              changeset,
              :directory_id,
              reservation.directory_id
            )
        end
      end
    end

    update :update do
      primary? true
      accept [:closed_at, :name, :color]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :tmux_name, :string, allow_nil?: false

    # Display name. Nil uses the action's default name.
    attribute :name, :string, constraints: [trim?: true, min_length: 1, max_length: 80]

    attribute :color, :string, constraints: [match: ~r/^#[0-9a-f]{6}$/]

    attribute :closed_at, :utc_datetime_usec

    # Opaque ID passed to the agent's notification hooks; nil when notifications were off.
    attribute :launch_id, :uuid
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :reservation, Minions.Workflow.Reservation
    belongs_to :directory, Minions.Workflow.WorkingDirectory, allow_nil?: false
    belongs_to :owner, Minions.Accounts.User, allow_nil?: false
  end

  identities do
    identity :unique_launch_id, [:launch_id]
  end
end
