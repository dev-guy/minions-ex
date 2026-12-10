defmodule Minions.Workflow.Plan do
  @moduledoc """
  A named, ordered selection of tracked tickets, optionally for one Linear
  cycle (`Ticket.cycle`). Execution state lives on work items; `queue` only
  reports it and never reserves or starts anything.
  """

  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshTypescript.Resource]

  postgres do
    table "workflow_plans"
    repo Minions.Repo
  end

  typescript do
    type_name "Plan"
  end

  actions do
    defaults [:read]

    read :list do
      prepare build(sort: [inserted_at: :desc, id: :asc])
    end

    create :create do
      primary? true
      accept [:name, :cycle]
    end

    # Separate from :configure so renaming the cycle doesn't refuse an open edit.
    update :set_cycle do
      accept [:cycle]
    end

    update :configure do
      accept [:entries]
      argument :version, :integer, allow_nil?: false
      # The entries check reads tickets and the plan's current entries.
      require_atomic? false

      validate {Minions.Workflow.Plan.ExpectedVersion, []}
      validate {Minions.Workflow.Plan.ValidEntries, []}, before_action?: true
      change optimistic_lock(:version)
    end
  end

  policies do
    policy always() do
      authorize_if actor_present()
    end
  end

  attributes do
    uuid_primary_key :id, public?: true

    attribute :name, :string,
      public?: true,
      allow_nil?: false,
      constraints: [trim?: true, min_length: 1, max_length: 100]

    # A Linear cycle name, matching Ticket.cycle; any name is allowed so a plan
    # can name a cycle before minions has synced a ticket in it.
    attribute :cycle, :string, public?: true, constraints: [trim?: true, max_length: 100]

    attribute :entries, {:array, Minions.Workflow.PlanEntry},
      public?: true,
      allow_nil?: false,
      default: [],
      constraints: [max_length: 100]

    attribute :version, :integer, public?: true, allow_nil?: false, default: 1

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  calculations do
    calculate :queue, {:array, Minions.Workflow.Plan.QueueRow}, Minions.Workflow.Plan.Queue,
      public?: true,
      filterable?: false,
      sortable?: false

    calculate :unplanned,
              {:array, Minions.Workflow.Plan.TicketSummary},
              Minions.Workflow.Plan.Unplanned,
              public?: true,
              filterable?: false,
              sortable?: false
  end
end
