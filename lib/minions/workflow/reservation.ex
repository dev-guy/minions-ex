defmodule Minions.Workflow.Reservation do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "reservations"
    repo Minions.Repo

    custom_indexes do
      index [:directory_id],
        unique: true,
        where: "released_at IS NULL",
        name: "reservations_active_directory"

      index [:work_item_id],
        unique: true,
        where: "released_at IS NULL",
        name: "reservations_active_work_item"
    end
  end

  typescript do
    type_name "Reservation"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :comment, :string, public?: true, constraints: [max_length: 5000]
    attribute :released_at, :utc_datetime_usec, public?: true, allow_nil?: true
    attribute :actor, :string, public?: true, allow_nil?: false, default: "local_user"
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :work_item, Minions.Workflow.WorkItem, allow_nil?: false, public?: true
    belongs_to :directory, Minions.Workflow.WorkingDirectory, allow_nil?: false, public?: true
  end
end
