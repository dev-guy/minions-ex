defmodule Minions.Repo.Migrations.NotificationHarness do
  @moduledoc """
  Stores each inbox item's harness key, which its chip shows, and backfills it
  from the provider. Generated with `mix ash.codegen notification_harness`.
  """

  use Ecto.Migration

  def up do
    alter table(:agent_notifications) do
      add(:harness, :text)
    end

    # Rows so far came from the two providers that map one to one onto harnesses.
    execute("""
    UPDATE agent_notifications
    SET harness = CASE provider WHEN 'claude_code' THEN 'claude' ELSE 'codex' END
    """)

    alter table(:agent_notifications) do
      modify(:harness, :text, null: false)
    end
  end

  def down do
    alter table(:agent_notifications) do
      remove(:harness)
    end
  end
end
