defmodule Minions.Workflow.Model do
  @moduledoc """
  A model name offered when choosing a model for one harness; reasoning effort is
  chosen separately. A model is whatever that harness's CLI takes as `--model`, so the
  same name can be listed under two harnesses.
  """

  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "models"
    repo Minions.Repo

    references do
      reference :harness, on_delete: :restrict
    end
  end

  typescript do
    type_name "Model"
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      prepare build(sort: [name: :asc])
    end

    create :create do
      primary? true
      accept [:name, :harness_id]
    end
  end

  attributes do
    uuid_primary_key :id, public?: true

    attribute :name, :string,
      public?: true,
      allow_nil?: false,
      constraints: [trim?: true, match: ~r/^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,119}$/]

    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :harness, Minions.Agents.Harness, allow_nil?: false, public?: true
  end

  identities do
    identity :unique_name, [:harness_id, :name], message: "This model is already in the list."
  end

  @doc "Adds a model to a harness's list. Call inside a launch's transaction."
  def remember!(harness, name) do
    import Minions.Workflow.Store, only: [find: 2, create: 2]

    unless find(__MODULE__, harness_id: harness.id, name: name),
      do: create(__MODULE__, %{name: name, harness_id: harness.id})

    :ok
  end
end
