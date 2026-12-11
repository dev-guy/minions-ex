defmodule Minions.Workflow.Ticket do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "tickets"
    repo Minions.Repo
  end

  typescript do
    type_name "Ticket"
  end

  actions do
    defaults [:read, :destroy, create: :*, update: :*]

    update :set_archived do
      accept [:archived]
    end

    read :status_options do
      prepare build(
                select: [:linear_status],
                distinct: [:linear_status],
                sort: [linear_status: :asc]
              )
    end

    read :cycle_options do
      prepare build(select: [:cycle], distinct: [:cycle], sort: [cycle: :asc])
    end

    # Each team numbers its own cycles, so plans name a cycle with its team.
    read :team_cycle_options do
      filter expr(not is_nil(cycle))

      prepare build(
                select: [:team_key, :cycle],
                distinct: [:team_key, :cycle],
                sort: [team_key: :asc, cycle: :asc]
              )
    end

    read :list do
      # Matches title or description; identifier matches the ticket ID.
      argument :search, :string, default: ""
      argument :identifier, :string, default: ""
      argument :workflow_status, :string, default: ""

      argument :cycle, :string, default: ""
      argument :linear_status, :string, default: ""
      argument :archived, :boolean, allow_nil?: true
      # True keeps tickets with an active reservation; false keeps those without.
      argument :has_checkout, :boolean, allow_nil?: true

      # Columns in precedence order; a leading "-" sorts that column descending.
      argument :sort, {:array, :string},
        default: [],
        constraints: [
          max_length: 8,
          items: [
            match:
              ~r/^-?(identifier|archived|title|checkout|linear_status|workflow_status|assignee|linear_created_at|cycle)$/
          ]
        ]

      prepare fn query, _context ->
        require Ash.Query
        search = String.trim(Ash.Query.get_argument(query, :search) || "")
        identifier = String.trim(Ash.Query.get_argument(query, :identifier) || "")
        status = Ash.Query.get_argument(query, :workflow_status) || ""

        fields = %{
          # IDs sort by team, then by ticket number as an integer.
          "identifier" => [:team_key, :ticket_number],
          "archived" => :archived,
          "title" => :title,
          "checkout" => :reserved_checkout_sort,
          "linear_status" => :linear_status,
          "workflow_status" => :workflow_status_sort,
          "assignee" => :assignee,
          "cycle" => :cycle,
          "linear_created_at" => :linear_created_at
        }

        # Preparations run even when an argument failed validation, which then
        # rejects the query; an unknown column is skipped here.
        sort_on = fn column, direction ->
          fields |> Map.get(column, []) |> List.wrap() |> Enum.map(&{&1, direction})
        end

        sorts =
          query
          |> Ash.Query.get_argument(:sort)
          |> List.wrap()
          |> Enum.flat_map(fn
            "-" <> column -> sort_on.(column, :desc_nils_last)
            column -> sort_on.(column, :asc_nils_last)
          end)
          |> Enum.uniq_by(&elem(&1, 0))

        # Ticket ID, then id, break ties so pages stay stable.
        query =
          Ash.Query.sort(
            query,
            sorts ++
              Enum.reject(
                [team_key: :asc, ticket_number: :asc, id: :asc],
                &Keyword.has_key?(sorts, elem(&1, 0))
              )
          )

        query =
          if search == "",
            do: query,
            else:
              Ash.Query.filter(
                query,
                contains(string_downcase(title), ^String.downcase(search)) or
                  contains(string_downcase(description), ^String.downcase(search))
              )

        query =
          if identifier == "",
            do: query,
            else:
              Ash.Query.filter(
                query,
                contains(string_downcase(identifier), ^String.downcase(identifier))
              )

        linear_status = Ash.Query.get_argument(query, :linear_status) || ""
        archived = Ash.Query.get_argument(query, :archived)

        query =
          case Ash.Query.get_argument(query, :cycle) || "" do
            "" -> query
            "__none__" -> Ash.Query.filter(query, is_nil(cycle))
            value -> Ash.Query.filter(query, cycle == ^value)
          end

        query =
          if linear_status == "",
            do: query,
            else: Ash.Query.filter(query, linear_status == ^linear_status)

        query =
          if is_nil(archived), do: query, else: Ash.Query.filter(query, archived == ^archived)

        query =
          case Ash.Query.get_argument(query, :has_checkout) do
            nil ->
              query

            true ->
              Ash.Query.filter(
                query,
                exists(work_items, not is_nil(active_reservation.id)) or
                  exists(additional_work_items, not is_nil(active_reservation.id))
              )

            false ->
              Ash.Query.filter(
                query,
                not exists(work_items, not is_nil(active_reservation.id)) and
                  not exists(additional_work_items, not is_nil(active_reservation.id))
              )
          end

        if status == "",
          do: query,
          else:
            Ash.Query.filter(
              query,
              exists(work_items, status == ^status) or
                exists(additional_work_items, status == ^status)
            )
      end

      pagination offset?: true,
                 countable: true,
                 default_limit: 25,
                 max_page_size: 100,
                 required?: true
    end
  end

  changes do
    change Minions.Workflow.Ticket.SplitIdentifier, on: [:create, :update]
  end

  attributes do
    uuid_primary_key :id
    attribute :linear_id, :string, public?: true, allow_nil?: false
    attribute :identifier, :string, public?: true, allow_nil?: false
    # Derived from identifier ("CORE-1234" is team CORE, number 1234), so ticket
    # IDs sort by team and then numerically.
    attribute :team_key, :string, public?: true, allow_nil?: true
    attribute :ticket_number, :integer, public?: true, allow_nil?: true
    attribute :title, :string, public?: true, allow_nil?: false
    attribute :url, :string, public?: true, allow_nil?: true
    attribute :description, :string, public?: true, allow_nil?: true
    attribute :linear_status, :string, public?: true, allow_nil?: true
    attribute :linear_state_type, :string, public?: true, allow_nil?: true
    attribute :archived, :boolean, public?: true, allow_nil?: false, default: false
    attribute :cycle, :string, public?: true, allow_nil?: true
    attribute :assignee, :string, public?: true, allow_nil?: true
    # Set when the ticket is a Linear sub-issue.
    attribute :parent_identifier, :string, public?: true, allow_nil?: true
    attribute :parent_title, :string, public?: true, allow_nil?: true
    attribute :linear_created_at, :utc_datetime_usec, public?: true, allow_nil?: true
    attribute :synced_at, :utc_datetime_usec, public?: true, allow_nil?: true
    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    has_many :work_items, Minions.Workflow.WorkItem, destination_attribute: :ticket_id

    many_to_many :additional_work_items, Minions.Workflow.WorkItem do
      through Minions.Workflow.WorkItemTicket
      source_attribute_on_join_resource :ticket_id
      destination_attribute_on_join_resource :work_item_id
    end
  end

  calculations do
    calculate :reserved_checkout_sort,
              :string,
              expr(
                fragment("LEAST(?, ?)", primary_reserved_checkout, additional_reserved_checkout)
              )

    # The earliest workflow stage among the ticket's work items.
    calculate :workflow_status_sort,
              :integer,
              expr(
                fragment(
                  "LEAST(?, ?)",
                  primary_workflow_status_rank,
                  additional_workflow_status_rank
                )
              )
  end

  aggregates do
    min :primary_workflow_status_rank, :work_items, :status_rank
    min :additional_workflow_status_rank, :additional_work_items, :status_rank

    min :primary_reserved_checkout,
        [:work_items, :active_reservation, :checkout],
        :checkout_sort_name

    min :additional_reserved_checkout,
        [:additional_work_items, :active_reservation, :checkout],
        :checkout_sort_name
  end

  identities do
    identity :linear_id, [:linear_id]
    identity :identifier, [:identifier]
  end
end
