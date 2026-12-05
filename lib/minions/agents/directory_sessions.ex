defmodule Minions.Agents.DirectorySessions do
  @moduledoc "Finds open sessions anchored to a registered directory."
  alias Minions.Agents.{Session, ShellSession}
  require Ash.Query

  def open_agent?(directory_id) do
    Session
    |> Ash.Query.filter(is_nil(closed_at) and directory_id == ^directory_id)
    |> Ash.exists?()
  end

  def open_count(directory_id) do
    agents =
      Session
      |> Ash.Query.filter(is_nil(closed_at) and directory_id == ^directory_id)
      |> Ash.read!()

    shells =
      ShellSession
      |> Ash.Query.filter(is_nil(closed_at) and directory_id == ^directory_id)
      |> Ash.read!()

    length(agents) + length(shells)
  end

  # Stops only the owner's sessions; other accounts' sessions keep running.
  def stop_owned(directory_id, owner_id) do
    for {resource, close} <- [
          {Session, &Minions.Agents.Actions.close!/1},
          {ShellSession, &Minions.Agents.Shells.close!/1}
        ],
        session <-
          resource
          |> Ash.Query.filter(
            is_nil(closed_at) and directory_id == ^directory_id and owner_id == ^owner_id
          )
          |> Ash.read!(),
        do: close.(session)

    :ok
  end

  def open_colors(directory_id) do
    [Session, ShellSession]
    |> Enum.flat_map(fn resource ->
      resource
      |> Ash.Query.filter(is_nil(closed_at) and directory_id == ^directory_id)
      |> Ash.read!()
    end)
    |> Enum.map(& &1.color)
    |> Enum.reject(&is_nil/1)
  end
end
