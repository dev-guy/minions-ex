defmodule Minions.Workflow.SessionSettings do
  @moduledoc """
  Installation-wide sign-in limits, set by administrators: the idle timeout users get
  by default and the longest one any user may choose.
  """
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer

  @fields [:default_idle_minutes, :max_idle_minutes]
  @defaults %{default_idle_minutes: 30, max_idle_minutes: 120}

  postgres do
    table "session_settings"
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

  validations do
    validate compare(:default_idle_minutes, less_than_or_equal_to: :max_idle_minutes),
      message: "The default can't be longer than the maximum."
  end

  attributes do
    attribute :name, :string,
      primary_key?: true,
      allow_nil?: false,
      default: "global",
      writable?: false

    attribute :default_idle_minutes, :integer,
      allow_nil?: false,
      default: 30,
      constraints: [min: 5, max: 1440]

    attribute :max_idle_minutes, :integer,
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

  @doc "Refuses a user's own idle timeout when it is longer than the maximum."
  def check_choice(minutes) do
    max = current().max_idle_minutes

    if (minutes || 0) > max do
      {:error,
       Minions.Workflow.Error.exception(
         code: "idle_timeout_too_long",
         detail: "The longest idle timeout allowed is #{max} minutes."
       )}
    else
      :ok
    end
  end

  @doc """
  The user's idle timeout in minutes: their own choice, or the default when they
  have none, never longer than the maximum.
  """
  def idle_minutes(user, settings \\ current()) do
    min(
      Map.get(user, :idle_timeout_minutes) || settings.default_idle_minutes,
      settings.max_idle_minutes
    )
  end
end
