defmodule Minions.Workflow.TmuxSettings do
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer

  @fields [:application_escape, :escape_time, :history_limit, :scrollbars]
  @defaults %{application_escape: true, escape_time: 10, history_limit: 20_000, scrollbars: true}

  postgres do
    table "tmux_settings"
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

    attribute :application_escape, :boolean, allow_nil?: false, default: true

    attribute :escape_time, :integer,
      allow_nil?: false,
      default: 10,
      constraints: [min: 0, max: 2000]

    attribute :history_limit, :integer,
      allow_nil?: false,
      default: 20_000,
      constraints: [min: 0, max: 1_000_000]

    attribute :scrollbars, :boolean, allow_nil?: false, default: true
  end

  def defaults, do: @defaults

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
