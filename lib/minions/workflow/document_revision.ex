defmodule Minions.Workflow.DocumentRevision do
  @moduledoc "An immutable historical revision or the editable latest version of a document."
  use Ash.Resource,
    otp_app: :minions,
    domain: Minions.Workflow,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshTypescript.Resource]

  postgres do
    table "document_revisions"
    repo Minions.Repo

    custom_indexes do
      index [:document_id, :inserted_at, :id]
    end

    # Deleting a document deletes its history.
    references do
      reference :document, on_delete: :delete
    end
  end

  typescript do
    type_name "DocumentRevision"
  end

  actions do
    defaults [:read]

    read :history do
      argument :document_id, :uuid, allow_nil?: false

      # Thins the list to at most this many versions per hour: each hour, in the
      # viewer's own time, splits into equal slots and the last saved version of
      # each slot stays. The first version always stays.
      argument :per_hour, :integer, constraints: [min: 1, max: 60]

      # The viewer's offset from UTC, as JavaScript's getTimezoneOffset() gives it
      # (UTC minus local), so slots start on the viewer's own hours.
      argument :utc_offset_minutes, :integer,
        default: 0,
        constraints: [min: -24 * 60, max: 24 * 60]

      # Versions last saved in [from, to); either end may be left open.
      argument :from, :utc_datetime_usec
      argument :to, :utc_datetime_usec

      filter expr(
               document_id == ^arg(:document_id) and
                 (is_nil(^arg(:from)) or updated_at >= ^arg(:from)) and
                 (is_nil(^arg(:to)) or updated_at < ^arg(:to))
             )

      prepare &thin_history/2
      prepare build(sort: [inserted_at: :desc, id: :desc])

      pagination offset?: true,
                 countable: true,
                 default_limit: 20,
                 max_page_size: 100,
                 required?: false
    end

    create :initial do
      accept [:document_id, :title, :content]
      change set_attribute(:kind, :created)
      change relate_actor(:author)
    end

    create :create do
      primary? true
      accept [:document_id, :title, :content]
      argument :previous_id, :uuid, allow_nil?: false
      argument :previous_lock_version, :integer, allow_nil?: false

      change fn changeset, _context ->
        Ash.Changeset.before_action(changeset, fn changeset ->
          verify_current(
            changeset,
            Ash.Changeset.get_attribute(changeset, :document_id),
            Ash.Changeset.get_argument(changeset, :previous_id),
            Ash.Changeset.get_argument(changeset, :previous_lock_version)
          )
        end)
      end

      change relate_actor(:author)
      change &announce/2
    end

    update :autosave do
      accept [:title, :content]
      require_atomic? false
      argument :lock_version, :integer, allow_nil?: false

      # Each version is one person's edits; someone else's start a new version.
      validate fn %{data: revision}, %{actor: actor} ->
        if actor && actor.id == revision.author_id,
          do: :ok,
          else: {:error, message: "another person's version can't be changed"}
      end

      change fn changeset, _context ->
        Ash.Changeset.before_action(changeset, fn %{data: revision} = changeset ->
          verify_current(
            changeset,
            revision.document_id,
            revision.id,
            Ash.Changeset.get_argument(changeset, :lock_version)
          )
        end)
      end

      change optimistic_lock(:lock_version)
      change &announce/2
    end
  end

  # Every saved image is one of this document's own, and images no version
  # uses any more are swept; see DocumentImage.adopt/2 and sweep/1.
  changes do
    change fn changeset, _context ->
             changeset
             |> Ash.Changeset.before_action(&adopt_images/1)
             |> Ash.Changeset.after_action(fn _changeset, revision ->
               :ok = Minions.Workflow.DocumentImage.sweep(revision.document_id)
               {:ok, revision}
             end)
           end,
           on: [:create, :update]
  end

  validations do
    validate fn changeset, _context ->
      case Ash.Changeset.get_attribute(changeset, :content) do
        %{"ops" => ops} when is_list(ops) -> :ok
        _ -> {:error, field: :content, message: "must be a rich text document"}
      end
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string,
      public?: true,
      allow_nil?: false,
      constraints: [trim?: true, max_length: 200]

    # Quill Delta: %{"ops" => [...]}
    attribute :content, :map, public?: true, allow_nil?: false

    attribute :kind, :atom,
      public?: true,
      allow_nil?: false,
      default: :edit,
      constraints: [one_of: [:created, :edit]]

    attribute :lock_version, :integer, public?: true, allow_nil?: false, default: 1

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :document, Minions.Workflow.Document, allow_nil?: false, public?: true
    belongs_to :author, Minions.Accounts.User, domain: Minions.Accounts, allow_nil?: false
  end

  calculations do
    calculate :authored_by_me, :boolean, expr(author_id == ^actor(:id)), public?: true

    calculate :author_name,
              :string,
              expr(
                if string_length(
                     string_trim(string_join([author_first_name, author_last_name], " "))
                   ) > 0 do
                  string_trim(string_join([author_first_name, author_last_name], " "))
                else
                  type(author_username, :string) || type(author_email, :string)
                end
              ),
              public?: true
  end

  # User reads are admin-only. These skip User policies so every viewer of a
  # revision sees who saved it, without being able to read users directly.
  aggregates do
    first :author_first_name, :author, :first_name, authorize?: false
    first :author_last_name, :author, :last_name, authorize?: false
    first :author_username, :author, :username, authorize?: false
    first :author_email, :author, :email, authorize?: false
  end

  # Not on :initial, which runs inside Document's :start; that announces itself.
  defp announce(changeset, _context) do
    Minions.Workflow.Document.broadcast_after_commit(changeset, "saved", fn revision ->
      %{
        documentId: revision.document_id,
        revisionId: revision.id,
        lockVersion: revision.lock_version,
        newRevision: changeset.action_type == :create
      }
    end)
  end

  require Ash.Query

  defp thin_history(query, _context) do
    case Ash.Query.get_argument(query, :per_hour) do
      nil ->
        query

      per_hour ->
        offset = Ash.Query.get_argument(query, :utc_offset_minutes) || 0

        Ash.Query.filter(
          query,
          kind == :created or
            fragment(
              """
              ? IN (
                SELECT ranked.id FROM (
                  SELECT r.id, row_number() OVER (
                    PARTITION BY floor(
                      extract(epoch FROM r.updated_at - make_interval(mins => ?::integer))
                        * ?::integer / 3600
                    )
                    ORDER BY r.updated_at DESC, r.id DESC
                  ) AS place
                  FROM document_revisions AS r
                  WHERE r.document_id = ?
                ) AS ranked
                WHERE ranked.place = 1
              )
              """,
              id,
              ^offset,
              ^per_hour,
              document_id
            )
        )
    end
  end

  defp adopt_images(changeset) do
    if Ash.Changeset.changing_attribute?(changeset, :content) do
      content = Ash.Changeset.get_attribute(changeset, :content)
      document_id = Ash.Changeset.get_attribute(changeset, :document_id)

      case Minions.Workflow.DocumentImage.adopt(content, document_id) do
        {:ok, ^content} ->
          changeset

        {:ok, adopted} ->
          Ash.Changeset.force_change_attribute(changeset, :content, adopted)

        {:error, message} ->
          Ash.Changeset.add_error(changeset, field: :content, message: message)
      end
    else
      changeset
    end
  end

  defp verify_current(changeset, document_id, expected_id, expected_version) do
    # Serialize both kinds of writes within the Ash action transaction.
    Minions.Repo.query!("SELECT id FROM documents WHERE id = $1::text::uuid FOR UPDATE", [
      document_id
    ])

    latest =
      __MODULE__
      |> Ash.Query.for_read(:history, %{document_id: document_id})
      |> Ash.read_first(authorize?: false)

    case latest do
      {:ok, %{id: ^expected_id, lock_version: ^expected_version}} ->
        changeset

      {:ok, _} ->
        Ash.Changeset.add_error(changeset, "the document was changed by someone else")

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end
end
