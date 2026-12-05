defmodule Minions.Workflow.Document do
  @moduledoc "A shared document, such as a note or a plan, with its own revision history."

  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "documents"
    repo Minions.Repo
  end

  typescript do
    type_name "Document"
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    create :start do
      accept [:type]
      argument :title, :string, allow_nil?: false
      # A copy starts with the content of the document it copies.
      argument :content, :map, default: %{"ops" => []}

      change fn changeset, %{actor: actor} ->
        Ash.Changeset.after_action(changeset, fn changeset, document ->
          attributes = %{
            document_id: document.id,
            title: Ash.Changeset.get_argument(changeset, :title),
            content: Ash.Changeset.get_argument(changeset, :content)
          }

          with {:ok, _} <-
                 Ash.create(Minions.Workflow.DocumentRevision, attributes,
                   action: :initial,
                   actor: actor
                 ) do
            {:ok, document}
          end
        end)
      end
    end
  end

  attributes do
    uuid_primary_key :id, public?: true

    attribute :type, :atom,
      public?: true,
      allow_nil?: false,
      constraints: [one_of: [:note, :plan]]

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    has_many :revisions, Minions.Workflow.DocumentRevision
  end

  aggregates do
    first :title, :revisions, :title do
      public? true
      sort inserted_at: :desc, id: :desc
    end
  end
end
