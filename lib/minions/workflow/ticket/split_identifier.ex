defmodule Minions.Workflow.Ticket.SplitIdentifier do
  @moduledoc """
  Keeps a ticket's `team_key` and `ticket_number` in step with its identifier.

  Linear identifiers are a team key and a number ("CORE-1234"). An identifier
  that doesn't match keeps the whole identifier as its team key and no number.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    if Ash.Changeset.changing_attribute?(changeset, :identifier) do
      {team_key, number} = split(Ash.Changeset.get_attribute(changeset, :identifier))

      Ash.Changeset.force_change_attributes(changeset,
        team_key: team_key,
        ticket_number: number
      )
    else
      changeset
    end
  end

  # An atomic update carries a new identifier as a plain value in its atomics.
  @impl true
  def atomic(changeset, opts, context) do
    case Keyword.fetch(changeset.atomics, :identifier) do
      {:ok, identifier} when is_binary(identifier) ->
        {team_key, number} = split(identifier)
        {:atomic, %{team_key: team_key, ticket_number: number}}

      {:ok, _expression} ->
        {:not_atomic, "the identifier can only be split when set to a value"}

      :error ->
        {:ok, change(changeset, opts, context)}
    end
  end

  @doc "Splits an identifier into its team key and ticket number."
  def split(identifier) when is_binary(identifier) do
    case Regex.run(~r/^(.+)-(\d+)$/, identifier) do
      [_, team_key, number] -> {team_key, String.to_integer(number)}
      nil -> {identifier, nil}
    end
  end

  def split(_identifier), do: {nil, nil}
end
