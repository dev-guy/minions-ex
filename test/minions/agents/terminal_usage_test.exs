defmodule Minions.Agents.TerminalUsageTest do
  use Minions.DataCase, async: true
  alias Minions.Agents.{Session, ShellSession, TerminalUsage}
  alias Minions.Workflow.{Repository, Store, Checkout}

  setup do
    repository =
      Store.create(Repository, %{name: "example/app", remote: "https://github.com/example/app"})

    checkout =
      Store.create(Checkout, %{
        path: "/tmp/#{Ash.UUID.generate()}",
        kind: "clone",
        repository_id: repository.id
      })

    %{checkout: checkout}
  end

  test "shell usage persists and older events cannot overwrite newer usage", %{
    checkout: checkout
  } do
    session = %ShellSession{checkout_id: checkout.id}
    first = ~U[2026-11-10 01:02:03.000000Z]
    latest = DateTime.add(first, 65, :second)
    assert is_nil(checkout.last_terminal_used_at)
    assert %{status: :success} = TerminalUsage.record(session, latest)
    assert %{status: :success} = TerminalUsage.record(session, first)
    assert Store.get(Checkout, checkout.id).last_terminal_used_at == latest
  end

  test "agent usage is associated with its checkout without a ticket reservation", %{
    checkout: checkout
  } do
    at = DateTime.utc_now()

    assert %{status: :success} =
             TerminalUsage.record(%Session{checkout_id: checkout.id}, at)

    assert Store.get(Checkout, checkout.id).last_terminal_used_at == at
  end
end
