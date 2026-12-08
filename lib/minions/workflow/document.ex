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

  @topic "documents"

  @doc "The PubSub topic every document save, start and delete is announced on."
  def topic, do: @topic

  @doc "Announces `event` to open document views, as `{:documents, event, payload}`."
  def broadcast(event, payload),
    do: Phoenix.PubSub.broadcast(Minions.PubSub, @topic, {:documents, event, payload})

  # Announced only once committed, so a view that fetches on the news sees it.
  def broadcast_after_commit(changeset, event, payload) do
    Ash.Changeset.after_transaction(changeset, fn _changeset, result ->
      with {:ok, record} <- result, do: broadcast(event, payload.(record))
      result
    end)
  end

  actions do
    defaults [:read]

    destroy :destroy do
      primary? true
      require_atomic? false

      change fn changeset, _context ->
        broadcast_after_commit(changeset, "deleted", &%{documentId: &1.id})
      end
    end

    # Signs the browser in to the document socket (`MinionsWeb.DocumentSocket`).
    action :live_token, :string do
      run fn _input, %{actor: actor} ->
        if actor,
          do: {:ok, Phoenix.Token.sign(MinionsWeb.Endpoint, "document-socket", actor.id)},
          else: {:error, "Sign in to continue"}
      end
    end

    read :list do
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    create :start do
      accept [:type]
      argument :title, :string, allow_nil?: false
      # A copy starts with the content of the document it copies.
      argument :content, :map, default: %{"ops" => []}

      change fn changeset, _context ->
        broadcast_after_commit(changeset, "created", &%{documentId: &1.id})
      end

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
