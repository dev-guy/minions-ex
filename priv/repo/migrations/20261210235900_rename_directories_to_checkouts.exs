defmodule Minions.Repo.Migrations.RenameDirectoriesToCheckouts do
  @moduledoc """
  Renames the Directory concept to Checkout: the working_directories table, the
  directory_id columns that reference it, and their keys and indexes.
  """

  use Ecto.Migration

  @references ~w(agent_sessions reservations shell_sessions)

  def up do
    rename table(:working_directories), to: table(:checkouts)
    execute "ALTER TABLE checkouts RENAME CONSTRAINT working_directories_pkey TO checkouts_pkey"

    execute "ALTER TABLE checkouts RENAME CONSTRAINT working_directories_repository_id_fkey TO checkouts_repository_id_fkey"

    execute "ALTER INDEX working_directories_path_index RENAME TO checkouts_path_index"

    for table <- @references do
      rename table(table), :directory_id, to: :checkout_id

      execute "ALTER TABLE #{table} RENAME CONSTRAINT #{table}_directory_id_fkey TO #{table}_checkout_id_fkey"
    end

    execute "ALTER INDEX reservations_active_directory RENAME TO reservations_active_checkout"

    rename table(:refresh_settings), :directory_scan_minutes, to: :checkout_scan_minutes

    execute "UPDATE oban_jobs SET queue = 'checkout_scans' WHERE queue = 'directory_scans'"

    execute """
    UPDATE oban_jobs SET args = jsonb_set(args, '{kind}', '"checkouts"')
    WHERE args->>'kind' = 'directories'
    """

    execute """
    UPDATE oban_jobs SET args = jsonb_set(args, '{subject}', '"checkout"')
    WHERE args->>'subject' = 'directory'
    """
  end

  def down do
    execute """
    UPDATE oban_jobs SET args = jsonb_set(args, '{subject}', '"directory"')
    WHERE args->>'subject' = 'checkout'
    """

    execute """
    UPDATE oban_jobs SET args = jsonb_set(args, '{kind}', '"directories"')
    WHERE args->>'kind' = 'checkouts'
    """

    execute "UPDATE oban_jobs SET queue = 'directory_scans' WHERE queue = 'checkout_scans'"

    rename table(:refresh_settings), :checkout_scan_minutes, to: :directory_scan_minutes

    execute "ALTER INDEX reservations_active_checkout RENAME TO reservations_active_directory"

    for table <- @references do
      execute "ALTER TABLE #{table} RENAME CONSTRAINT #{table}_checkout_id_fkey TO #{table}_directory_id_fkey"

      rename table(table), :checkout_id, to: :directory_id
    end

    execute "ALTER INDEX checkouts_path_index RENAME TO working_directories_path_index"

    execute "ALTER TABLE checkouts RENAME CONSTRAINT checkouts_repository_id_fkey TO working_directories_repository_id_fkey"

    execute "ALTER TABLE checkouts RENAME CONSTRAINT checkouts_pkey TO working_directories_pkey"
    rename table(:checkouts), to: table(:working_directories)
  end
end
