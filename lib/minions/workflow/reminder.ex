defmodule Minions.Workflow.Reminder do
  @moduledoc "A message shown to its owner when it comes due; dismissing it deletes it."

  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshTypescript.Resource]

  postgres do
    table "reminders"
    repo Minions.Repo

    references do
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:user_id, :due_at]
    end
  end

  typescript do
    type_name "Reminder"
  end

  actions do
    defaults [:read]

    read :list do
      prepare build(sort: [due_at: :asc, id: :asc])
    end

    create :create do
      primary? true
      accept [:message, :due_at]
      change relate_actor(:user)
    end

    update :snooze do
      accept [:due_at]
    end

    update :edit do
      accept [:message, :due_at]
    end

    destroy :dismiss do
      primary? true
    end
  end

  policies do
    policy action_type(:create) do
      authorize_if actor_present()
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if expr(user_id == ^actor(:id))
    end
  end

  validations do
    validate compare(:due_at, greater_than: &DateTime.utc_now/0),
      message: "must be in the future"
  end

  attributes do
    uuid_primary_key :id, public?: true

    attribute :message, :string,
      public?: true,
      allow_nil?: false,
      constraints: [trim?: true, max_length: 1000]

    attribute :due_at, :utc_datetime_usec, public?: true, allow_nil?: false

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :user, Minions.Accounts.User, domain: Minions.Accounts, allow_nil?: false
  end
end
