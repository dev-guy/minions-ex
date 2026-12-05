defmodule Minions.Repo.Migrations.RenamePlansToDocuments do
  @moduledoc """
  Generalizes plans into documents with a type. Existing plans keep their
  history and become documents of type `plan`.
  """

  use Ecto.Migration

  @renamed_constraints [
    {"documents", "plans_pkey", "documents_pkey"},
    {"document_revisions", "plan_revisions_pkey", "document_revisions_pkey"},
    {"document_revisions", "plan_revisions_plan_id_fkey", "document_revisions_document_id_fkey"},
    {"document_revisions", "plan_revisions_author_id_fkey",
     "document_revisions_author_id_fkey"}
  ]

  def up do
    rename(table(:plans), to: table(:documents))
    rename(table(:plan_revisions), to: table(:document_revisions))
    rename(table(:document_revisions), :plan_id, to: :document_id)

    for {table, old, new} <- @renamed_constraints do
      execute("ALTER TABLE #{table} RENAME CONSTRAINT #{old} TO #{new}")
    end

    execute(
      "ALTER INDEX plan_revisions_plan_id_inserted_at_id_index RENAME TO document_revisions_document_id_inserted_at_id_index"
    )

    # Every existing document was a plan; new documents must name their type.
    alter table(:documents) do
      add(:type, :text, null: false, default: "plan")
    end

    execute("ALTER TABLE documents ALTER COLUMN type DROP DEFAULT")

    execute("UPDATE document_revisions SET kind = 'created' WHERE kind = 'new_plan'")
  end

  def down do
    execute("UPDATE document_revisions SET kind = 'new_plan' WHERE kind = 'created'")

    # Plans had no type, so notes can't be told apart once this column is gone.
    alter table(:documents) do
      remove(:type)
    end

    execute(
      "ALTER INDEX document_revisions_document_id_inserted_at_id_index RENAME TO plan_revisions_plan_id_inserted_at_id_index"
    )

    for {table, old, new} <- @renamed_constraints do
      execute("ALTER TABLE #{table} RENAME CONSTRAINT #{new} TO #{old}")
    end

    rename(table(:document_revisions), :document_id, to: :plan_id)
    rename(table(:document_revisions), to: table(:plan_revisions))
    rename(table(:documents), to: table(:plans))
  end
end
