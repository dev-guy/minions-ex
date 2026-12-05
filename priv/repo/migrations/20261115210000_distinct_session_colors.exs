defmodule Minions.Repo.Migrations.DistinctSessionColors do
  use Ecto.Migration

  # Old muted palette -> new distinct palette, by position.
  @colors [
    {"#1d5d73", "#0f766e"},
    {"#6a3d7c", "#7c3aed"},
    {"#3b6b46", "#2e7d32"},
    {"#8a4a24", "#c2410c"},
    {"#33528f", "#1d4ed8"},
    {"#8a3352", "#be185d"},
    {"#5e5a1f", "#a16207"},
    {"#2d6466", "#0369a1"},
    {"#4b4f9a", "#c62828"},
    {"#7a4a6a", "#a21caf"}
  ]

  def up, do: remap(@colors)

  def down, do: remap(Enum.map(@colors, fn {old, new} -> {new, old} end))

  defp remap(pairs) do
    for table <- ~w(agent_sessions shell_sessions), {from, to} <- pairs do
      execute("UPDATE #{table} SET color = '#{to}' WHERE color = '#{from}'")
    end
  end
end
