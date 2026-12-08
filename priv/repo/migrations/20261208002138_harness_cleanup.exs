defmodule Minions.Repo.Migrations.HarnessCleanup do
  @moduledoc """
  Plain runs store "plain" as their skill instead of their harness key, the
  shared session prompt row is named `shared` instead of `codex`, and
  `agent_settings.name`, unread since settings were keyed by harness, is dropped.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE action_runs SET skill = 'plain' WHERE skill IN ('codex', 'claude', 'antigravity')
    """)

    execute("UPDATE prompt_settings SET name = 'shared' WHERE name = 'codex'")

    alter table(:agent_settings) do
      remove(:name)
    end
  end

  def down do
    alter table(:agent_settings) do
      add(:name, :text)
    end

    execute("UPDATE prompt_settings SET name = 'codex' WHERE name = 'shared'")
    execute("UPDATE action_runs SET skill = agent WHERE skill = 'plain'")
  end
end
