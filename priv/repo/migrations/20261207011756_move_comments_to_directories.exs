defmodule Minions.Repo.Migrations.MoveCommentsToDirectories do
  @moduledoc """
  Moves comments from reservations to the directories they reserved.

  A directory takes the comment of its active reservation, or else of its most
  recent reservation that had one. Rolling back puts each directory's comment
  on its active reservation, or else its most recent one.
  """

  use Ecto.Migration

  def up do
    alter table(:working_directories) do
      add(:comment, :text)
    end

    execute("""
    UPDATE working_directories d
    SET comment = r.comment
    FROM (
      SELECT DISTINCT ON (directory_id) directory_id, comment
      FROM reservations
      WHERE comment IS NOT NULL
      ORDER BY directory_id, (released_at IS NULL) DESC, inserted_at DESC
    ) r
    WHERE r.directory_id = d.id
    """)

    alter table(:reservations) do
      remove(:comment)
    end
  end

  def down do
    alter table(:reservations) do
      add(:comment, :text)
    end

    execute("""
    UPDATE reservations r
    SET comment = d.comment
    FROM working_directories d,
      (
        SELECT DISTINCT ON (directory_id) id
        FROM reservations
        ORDER BY directory_id, (released_at IS NULL) DESC, inserted_at DESC
      ) latest
    WHERE latest.id = r.id AND d.id = r.directory_id AND d.comment IS NOT NULL
    """)

    alter table(:working_directories) do
      remove(:comment)
    end
  end
end
