defmodule Minions.Agents.TerminalUsage do
  @moduledoc "Persists workspace terminal attachment and accepted input times."
  alias Minions.Agents.{Session, ShellSession}
  alias Minions.Workflow.WorkingDirectory
  require Ash.Query

  def record(session, at) do
    case directory_id(session) do
      nil ->
        :ok

      directory_id ->
        WorkingDirectory
        |> Ash.Query.filter(
          id == ^directory_id and
            (is_nil(last_terminal_used_at) or last_terminal_used_at < ^at)
        )
        |> Ash.bulk_update(:update, %{last_terminal_used_at: at}, strategy: :atomic)
    end
  end

  defp directory_id(%ShellSession{directory_id: id}), do: id

  defp directory_id(%Session{directory_id: id}), do: id

  defp directory_id(_), do: nil
end
