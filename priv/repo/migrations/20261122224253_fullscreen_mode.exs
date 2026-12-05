defmodule Minions.Repo.Migrations.FullscreenMode do
  @moduledoc """
  Replaces the tmux wrapper choice with its inverse, fullscreen mode, carrying saved
  choices over.
  """

  use Ecto.Migration

  def up do
    alter table(:action_runs) do
      add(:fullscreen, :boolean, null: false, default: false)
    end

    alter table(:users) do
      add(:codex_fullscreen, :boolean, null: false, default: false)
      add(:claude_fullscreen, :boolean, null: false, default: false)
    end

    execute("UPDATE action_runs SET fullscreen = NOT tmux_wrapper")

    execute("""
    UPDATE users
    SET codex_fullscreen = NOT codex_tmux_wrapper,
        claude_fullscreen = NOT claude_tmux_wrapper
    """)

    alter table(:action_runs) do
      remove(:tmux_wrapper)
    end

    alter table(:users) do
      remove(:codex_tmux_wrapper)
      remove(:claude_tmux_wrapper)
    end
  end

  def down do
    alter table(:users) do
      add(:claude_tmux_wrapper, :boolean, null: false, default: true)
      add(:codex_tmux_wrapper, :boolean, null: false, default: true)
    end

    alter table(:action_runs) do
      add(:tmux_wrapper, :boolean, null: false, default: true)
    end

    execute("""
    UPDATE users
    SET codex_tmux_wrapper = NOT codex_fullscreen,
        claude_tmux_wrapper = NOT claude_fullscreen
    """)

    execute("UPDATE action_runs SET tmux_wrapper = NOT fullscreen")

    alter table(:users) do
      remove(:claude_fullscreen)
      remove(:codex_fullscreen)
    end

    alter table(:action_runs) do
      remove(:fullscreen)
    end
  end
end
