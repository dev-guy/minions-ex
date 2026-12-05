defmodule Minions.Repo.Migrations.ClearAmbiguousCheckStatus do
  use Ecto.Migration

  def up do
    # Older reports used false for both passing and unfinished checks.
    execute("UPDATE work_items SET review_check_checks_failed = NULL WHERE review_check_checks_failed = FALSE")
  end

  def down do
    # The previous values cannot be recovered without misrepresenting pending checks.
    :ok
  end
end
