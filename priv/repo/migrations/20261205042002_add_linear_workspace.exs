defmodule Minions.Repo.Migrations.AddLinearWorkspace do
  @moduledoc """
  Stores the Linear workspace slug, set in Settings → Linear, that ticket links use.
  """

  use Ecto.Migration

  def up do
    alter table(:integrations) do
      add(:workspace, :text)
    end
  end

  def down do
    alter table(:integrations) do
      remove(:workspace)
    end
  end
end
