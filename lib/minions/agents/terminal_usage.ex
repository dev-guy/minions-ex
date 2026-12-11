defmodule Minions.Agents.TerminalUsage do
  @moduledoc "Persists workspace terminal attachment and accepted input times."
  alias Minions.Agents.{Session, ShellSession}
  alias Minions.Workflow.Checkout
  require Ash.Query

  def record(session, at) do
    case checkout_id(session) do
      nil ->
        :ok

      checkout_id ->
        Checkout
        |> Ash.Query.filter(
          id == ^checkout_id and
            (is_nil(last_terminal_used_at) or last_terminal_used_at < ^at)
        )
        |> Ash.bulk_update(:update, %{last_terminal_used_at: at}, strategy: :atomic)
    end
  end

  defp checkout_id(%ShellSession{checkout_id: id}), do: id

  defp checkout_id(%Session{checkout_id: id}), do: id

  defp checkout_id(_), do: nil
end
