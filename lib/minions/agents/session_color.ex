defmodule Minions.Agents.SessionColor do
  @moduledoc "Tab background colors that keep white text and icons readable."

  # Hues spread around the wheel so tabs stay distinguishable; each has at least
  # 4.9:1 contrast against white.
  @palette ~w(#0f766e #7c3aed #2e7d32 #c2410c #1d4ed8 #be185d #a16207 #0369a1 #c62828 #a21caf)

  def palette, do: @palette

  def valid?(color), do: color in @palette

  @doc "A random palette color, preferring colors not already in use."
  def pick(used) do
    case @palette -- used do
      [] -> Enum.random(@palette)
      available -> Enum.random(available)
    end
  end

  @doc """
  Assigns colors to sessions without one. Colors already used by any open session
  in the same directory, shell or agent, are avoided first.
  """
  def assign_missing(
        sessions,
        persist,
        open_colors \\ &Minions.Agents.DirectorySessions.open_colors/1
      ) do
    {sessions, _} =
      Enum.map_reduce(sessions, %{}, fn
        %{color: nil} = session, used ->
          directory_used =
            Map.get_lazy(used, session.directory_id, fn -> open_colors.(session.directory_id) end)

          color = pick(directory_used)

          {persist.(session, color),
           Map.put(used, session.directory_id, [color | directory_used])}

        session, used ->
          {session, used}
      end)

    sessions
  end
end
