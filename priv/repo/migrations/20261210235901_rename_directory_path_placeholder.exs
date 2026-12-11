defmodule Minions.Repo.Migrations.RenameDirectoryPathPlaceholder do
  @moduledoc """
  Skills name the checkout's path `checkout.path` now; saved skills that still
  say `directory.path` would no longer fill it in.
  """

  use Ecto.Migration

  def up, do: rename_placeholder("directory.path", "checkout.path")
  def down, do: rename_placeholder("checkout.path", "directory.path")

  defp rename_placeholder(from, to) do
    execute """
    UPDATE skill_definitions
    SET template = replace(template, '#{from}', '#{to}'),
        fields = replace(fields::text, '#{from}', '#{to}')::jsonb[]
    WHERE template LIKE '%#{from}%' OR fields::text LIKE '%#{from}%'
    """
  end
end
