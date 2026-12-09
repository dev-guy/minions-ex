defmodule Minions.Agents.Harness do
  @moduledoc """
  An agent CLI Minions can start, such as Claude Code, Codex or Antigravity. Rows are
  seeded by migration and only configured afterwards; a harness that is no longer
  wanted is disabled, so old runs keep their label. `key` is what runs and settings
  store; `executable` is the command, which need not match the key.
  """
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  alias Minions.Agents.{HarnessAdapter, Harnesses}

  @colors ~w(amber blue teal violet rose slate)
  @model_pattern ~r/^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,119}$/

  def colors, do: @colors

  postgres do
    table "harnesses"
    repo Minions.Repo
  end

  typescript do
    type_name "Harness"
  end

  actions do
    defaults [:read]

    read :list do
      prepare build(sort: [position: :asc, label: :asc])
    end

    update :configure do
      require_atomic? false

      accept [
        :label,
        :executable,
        :enabled,
        :position,
        :default_model,
        :default_effort,
        :color,
        :usage_command
      ]

      validate fn changeset, _context ->
        effort = Ash.Changeset.get_attribute(changeset, :default_effort)

        if effort in Ash.Changeset.get_attribute(changeset, :efforts),
          do: :ok,
          else: {:error, field: :default_effort, message: "is not one of this harness's efforts"}
      end

      validate fn changeset, _context ->
        if Ash.Changeset.get_attribute(changeset, :enabled) or
             Harnesses.enabled_count(changeset.data.id) > 0,
           do: :ok,
           else: {:error, field: :enabled, message: "Keep at least one harness enabled."}
      end

      # Readers see the change once it commits.
      change after_transaction(fn _changeset, result, _context ->
               Harnesses.invalidate()
               result
             end)
    end

    # Runs the harness to read its usage. The CLI takes up to a minute, so it runs
    # before the transaction; a failure keeps the last usage read and saves why.
    update :check_usage do
      require_atomic? false
      accept []

      change before_transaction(fn changeset, _context ->
               values =
                 case Minions.Agents.HarnessUsage.read(changeset.data) do
                   {:ok, text} -> %{usage: text, usage_error: nil}
                   {:error, message} -> %{usage_error: message}
                 end

               Ash.Changeset.force_change_attributes(
                 changeset,
                 Map.put(values, :usage_checked_at, DateTime.utc_now())
               )
             end)

      change after_transaction(fn _changeset, result, _context ->
               Harnesses.invalidate()
               result
             end)
    end
  end

  validations do
    validate one_of(:adapter, HarnessAdapter.adapter_keys())
    validate one_of(:color, @colors)
  end

  attributes do
    uuid_primary_key :id, public?: true

    attribute :key, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[a-z][a-z0-9_-]{0,39}$/]

    attribute :label, :string,
      public?: true,
      allow_nil?: false,
      constraints: [trim?: true, max_length: 40]

    # One of HarnessAdapter.adapter_keys/0; checked below.
    attribute :adapter, :string, public?: true, allow_nil?: false

    # A command name found on the PATH, or an absolute path. It is also the process
    # name tmux reports for a running agent.
    attribute :executable, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[^\s]{1,255}$/]

    attribute :enabled, :boolean, public?: true, allow_nil?: false, default: true
    attribute :position, :integer, public?: true, allow_nil?: false, default: 0

    attribute :default_model, :string,
      public?: true,
      constraints: [trim?: true, match: @model_pattern]

    attribute :default_effort, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[a-z][a-z0-9_-]{0,19}$/]

    attribute :efforts, {:array, :string},
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1, items: [match: ~r/^[a-z][a-z0-9_-]{0,19}$/]]

    attribute :skill_prefix, :string,
      public?: true,
      allow_nil?: false,
      constraints: [match: ~r/^[^\sA-Za-z0-9]$/]

    # A chip palette token; the CSS holds the colors.
    attribute :color, :string, public?: true, allow_nil?: false

    # What is typed into the CLI to show its plan's limits, such as /usage.
    attribute :usage_command, :string,
      public?: true,
      allow_nil?: false,
      default: "/usage",
      constraints: [trim?: true, match: ~r"^/\S.{0,79}$"]

    # The last usage read, as the CLI showed it: each reports credits, limits and
    # resets its own way.
    attribute :usage, :string,
      public?: true,
      constraints: [trim?: false, allow_empty?: true, max_length: 20_000]

    attribute :usage_checked_at, :utc_datetime_usec, public?: true
    # Why the last check failed, or nil when it read the usage.
    attribute :usage_error, :string, public?: true, constraints: [max_length: 20_000]

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    has_many :models, Minions.Workflow.Model, public?: true, sort: [name: :asc]
  end

  calculations do
    # Not cached: a CLI installed while Minions runs shows up on the next read.
    calculate :installed,
              :boolean,
              fn records, _context ->
                Enum.map(records, &Harnesses.installed?/1)
              end,
              public?: true,
              allow_nil?: false

    calculate :capabilities,
              :map,
              fn records, _context ->
                Enum.map(records, &HarnessAdapter.module!(&1.adapter).capabilities())
              end,
              public?: true,
              allow_nil?: false,
              constraints: [
                fields: [
                  inline: [type: :boolean, allow_nil?: false],
                  retry: [type: :boolean, allow_nil?: false],
                  skills: [type: :boolean, allow_nil?: false],
                  pr_assessment: [type: :boolean, allow_nil?: false],
                  inbox: [type: :boolean, allow_nil?: false]
                ]
              ]
  end

  identities do
    identity :unique_key, [:key]
  end
end
