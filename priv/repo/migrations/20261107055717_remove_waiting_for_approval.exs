defmodule Minions.Repo.Migrations.RemoveWaitingForApproval do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE work_items
    SET status = 'awaiting_human_approval'
    WHERE status = 'waiting_for_approval'
    """)

    execute("""
    UPDATE work_items
    SET qa_resume_status = 'awaiting_human_approval'
    WHERE qa_resume_status = 'waiting_for_approval'
    """)
  end

  # Keep normalized states on rollback; existing awaiting-human-approval items
  # cannot be distinguished from the migrated items. Historical events remain intact.
  def down, do: :ok
end
