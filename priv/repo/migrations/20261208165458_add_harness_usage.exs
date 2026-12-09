defmodule Minions.Repo.Migrations.AddHarnessUsage do
  @moduledoc """
  Lets minions read each harness's usage on a schedule, every two hours by default:
  the command that shows it, the last text it showed, when, and why the last check
  failed. Codex shows its limits under /status; its /usage is a menu.

  Generated with `mix ash.codegen add_harness_usage`, plus the Codex update.
  """

  use Ecto.Migration

  def up do
    alter table(:refresh_settings) do
      add(:harness_usage_minutes, :bigint, null: false, default: 120)
    end

    alter table(:harnesses) do
      add(:usage_command, :text, null: false, default: "/usage")
      add(:usage, :text)
      add(:usage_checked_at, :utc_datetime_usec)
      add(:usage_error, :text)
    end

    execute("UPDATE harnesses SET usage_command = '/status' WHERE adapter = 'codex'")
  end

  def down do
    alter table(:harnesses) do
      remove(:usage_error)
      remove(:usage_checked_at)
      remove(:usage)
      remove(:usage_command)
    end

    alter table(:refresh_settings) do
      remove(:harness_usage_minutes)
    end
  end
end
