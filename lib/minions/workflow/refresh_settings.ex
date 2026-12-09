defmodule Minions.Workflow.RefreshSettings do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer

  @fields [
    :git_active_seconds,
    :git_idle_seconds,
    :github_minutes,
    :directory_scan_minutes,
    :ticket_minutes,
    :harness_usage_minutes
  ]
  @defaults %{
    git_active_seconds: 30,
    git_idle_seconds: 60,
    github_minutes: 5,
    ticket_minutes: 15,
    directory_scan_minutes: 60,
    harness_usage_minutes: 120
  }

  postgres do
    table "refresh_settings"
    repo Minions.Repo
  end

  actions do
    defaults [:read]

    create :save do
      primary? true
      accept @fields
      upsert? true
      upsert_fields @fields
    end
  end

  attributes do
    attribute :name, :string,
      primary_key?: true,
      allow_nil?: false,
      default: "global",
      writable?: false

    attribute :git_active_seconds, :integer,
      allow_nil?: false,
      default: 30,
      constraints: [min: 10, max: 3600]

    attribute :git_idle_seconds, :integer,
      allow_nil?: false,
      default: 60,
      constraints: [min: 10, max: 3600]

    attribute :github_minutes, :integer,
      allow_nil?: false,
      default: 5,
      constraints: [min: 1, max: 1440]

    attribute :ticket_minutes, :integer,
      allow_nil?: false,
      default: 15,
      constraints: [min: 1, max: 1440]

    attribute :directory_scan_minutes, :integer,
      allow_nil?: false,
      default: 60,
      constraints: [min: 1, max: 1440]

    # Each check starts every enabled harness's CLI, so the floor is higher.
    attribute :harness_usage_minutes, :integer,
      allow_nil?: false,
      default: 120,
      constraints: [min: 5, max: 1440]
  end

  def current do
    case Minions.Workflow.Store.find(__MODULE__, name: "global") do
      nil -> @defaults
      settings -> Map.take(settings, @fields)
    end
  end

  def save(values) do
    with {:ok, settings} <- Ash.create(__MODULE__, values, action: :save) do
      {:ok, Map.take(settings, @fields)}
    end
  end
end
