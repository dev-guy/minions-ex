defmodule Minions.Repo.Migrations.SeparateSyncQueues do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE oban_jobs
    SET queue = CASE args->>'kind'
      WHEN 'github' THEN 'github_sync'
      WHEN 'directories' THEN 'directory_scans'
    END
    WHERE worker = 'Minions.Integrations.SyncWorker'
      AND queue = 'sync'
      AND state IN ('available', 'scheduled', 'retryable')
      AND args->>'kind' IN ('github', 'directories')
    """)
  end

  def down do
    execute("""
    UPDATE oban_jobs
    SET queue = 'sync'
    WHERE worker = 'Minions.Integrations.SyncWorker'
      AND queue IN ('github_sync', 'directory_scans')
      AND state IN ('available', 'scheduled', 'retryable')
    """)
  end
end
