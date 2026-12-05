defmodule Minions.Agents.TerminalUsageTest do
  use Minions.DataCase, async: true
  alias Minions.Agents.{Session, ShellSession, TerminalUsage}
  alias Minions.Workflow.{Repository, Store, WorkingDirectory}

  setup do
    repository =
      Store.create(Repository, %{name: "example/app", remote: "https://github.com/example/app"})

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/#{Ash.UUID.generate()}",
        kind: "clone",
        repository_id: repository.id
      })

    %{directory: directory}
  end

  test "shell usage persists and older events cannot overwrite newer usage", %{
    directory: directory
  } do
    session = %ShellSession{directory_id: directory.id}
    first = ~U[2026-11-10 01:02:03.000000Z]
    latest = DateTime.add(first, 65, :second)
    assert is_nil(directory.last_terminal_used_at)
    assert %{status: :success} = TerminalUsage.record(session, latest)
    assert %{status: :success} = TerminalUsage.record(session, first)
    assert Store.get(WorkingDirectory, directory.id).last_terminal_used_at == latest
  end

  test "agent usage is associated with its directory without a ticket reservation", %{
    directory: directory
  } do
    at = DateTime.utc_now()

    assert %{status: :success} =
             TerminalUsage.record(%Session{directory_id: directory.id}, at)

    assert Store.get(WorkingDirectory, directory.id).last_terminal_used_at == at
  end
end
