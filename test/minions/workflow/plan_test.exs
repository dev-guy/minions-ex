defmodule Minions.Workflow.PlanTest do
  use Minions.DataCase, async: true

  alias Minions.Workflow

  alias Minions.Workflow.{
    Repository,
    Reservation,
    Ticket,
    Checkout,
    WorkItem,
    WorkItemTicket
  }

  setup do
    %{actor: Ash.Seed.seed!(Minions.Accounts.User, %{username: "planner"})}
  end

  defp ticket(identifier, title, archived \\ false, cycle \\ nil) do
    Ash.create!(Ticket, %{
      linear_id: identifier,
      identifier: identifier,
      title: title,
      archived: archived,
      cycle: cycle
    })
  end

  defp work_item(ticket, repo_name, status) do
    repo =
      Ash.create!(Repository, %{name: repo_name, remote: "https://example.test/#{repo_name}"})

    Ash.create!(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id, status: status})
  end

  defp entry(ticket, depends_on \\ []), do: %{ticket_id: ticket.id, depends_on: depends_on}

  defp queue(plan, actor) do
    Workflow.get_plan!(plan.id, load: [:queue], actor: actor).queue
  end

  defp message(error), do: Exception.message(error)

  test "plans need a signed-in user", %{actor: actor} do
    assert {:error, %Ash.Error.Forbidden{}} = Workflow.create_plan("Week 1")
    assert {:ok, plan} = Workflow.create_plan("  Week 1 ", actor: actor)
    assert plan.name == "Week 1"
    assert Workflow.list_plans!() == []
    assert [%{id: id}] = Workflow.list_plans!(actor: actor)
    assert id == plan.id
  end

  test "a plan names Linear cycles that can change without refusing an open edit",
       %{actor: actor} do
    first = ticket("CORE-1", "First")

    plan =
      Workflow.create_plan!("Week 1", %{cycles: ["CORE · Cycle 42", "GROW · Cycle 7"]},
        actor: actor
      )

    assert plan.cycles == ["CORE · Cycle 42", "GROW · Cycle 7"]

    plan =
      Workflow.set_plan_cycles!(plan, [" CORE · Cycle 43 ", "CORE · Cycle 43", "GROW · Cycle 8"],
        actor: actor
      )

    assert {plan.cycles, plan.version} == {["CORE · Cycle 43", "GROW · Cycle 8"], 1}

    assert Workflow.configure_plan!(plan, [entry(first)], 1, actor: actor).version == 2
    assert Workflow.set_plan_cycles!(plan, [], actor: actor).cycles == []
  end

  test "unplanned lists unarchived tickets in the plan's cycles that it leaves out",
       %{actor: actor} do
    planned = ticket("CORE-1", "Planned", false, "Cycle 42")
    ticket("CORE-2", "Left out", false, "Cycle 42")
    ticket("CORE-3", "Archived", true, "Cycle 42")
    ticket("CORE-4", "Another cycle", false, "Cycle 43")
    ticket("GROW-1", "Other team's cycle", false, "Cycle 7")
    ticket("GROW-2", "Same number, other team", false, "Cycle 42")

    plan =
      Workflow.create_plan!("Week 1", %{cycles: ["CORE · Cycle 42", "GROW · Cycle 7"]},
        actor: actor
      )

    plan = Workflow.configure_plan!(plan, [entry(planned)], 1, actor: actor)

    unplanned = fn plan ->
      Workflow.get_plan!(plan.id, load: [:unplanned], actor: actor).unplanned
    end

    assert Enum.map(unplanned.(plan), & &1.identifier) == ["CORE-2", "GROW-1"]

    # A cycle without a team, as older plans have, matches every team.
    any_team = Workflow.create_plan!("Any team", %{cycles: ["Cycle 42"]}, actor: actor)
    assert Enum.map(unplanned.(any_team), & &1.identifier) == ["CORE-1", "CORE-2", "GROW-2"]

    assert unplanned.(Workflow.create_plan!("Anything", actor: actor)) == []
  end

  test "the queue keeps order and combines primary and additional work items", %{actor: actor} do
    first = ticket("CORE-10", "First ticket")
    second = ticket("CORE-20", "Second ticket")
    frontend = work_item(first, "frontend", "awaiting_testing")
    api = work_item(second, "api", "merged")
    Ash.create!(WorkItemTicket, %{ticket_id: first.id, work_item_id: api.id})

    plan = Workflow.create_plan!("Week 1", actor: actor)
    plan = Workflow.configure_plan!(plan, [entry(second), entry(first)], 1, actor: actor)
    assert plan.version == 2

    assert [second_row, first_row] = queue(plan, actor)
    assert %{ticket_id: id, state: :waiting, reason: "production_unverified"} = second_row
    assert id == second.id
    assert %{state: :ready, reason: "work_item_ready"} = first_row
    assert [%{id: api_id}, %{id: frontend_id, next_step: "verify"}] = first_row.work_items
    assert {api_id, frontend_id} == {api.id, frontend.id}
  end

  test "a ticket is done only when every work item is Done", %{actor: actor} do
    finished = ticket("CORE-30", "Finished ticket")
    shipping = ticket("CORE-40", "Shipping ticket")
    work_item(finished, "frontend", "done")
    work_item(finished, "api", "done")
    work_item(shipping, "web", "done")
    work_item(shipping, "worker", "merged")

    plan = Workflow.create_plan!("Week 2", actor: actor)
    plan = Workflow.configure_plan!(plan, [entry(finished), entry(shipping)], 1, actor: actor)

    assert [finished_row, shipping_row] = queue(plan, actor)
    assert %{state: :done, reason: "work_done"} = finished_row
    assert %{state: :waiting, reason: "production_unverified"} = shipping_row
  end

  test "a queued work item names its reserved checkout", %{actor: actor} do
    ticket = ticket("CORE-10", "Ticket")
    item = work_item(ticket, "frontend", "new")
    checkout = Ash.Seed.seed!(Checkout, %{path: "/tmp/plan-checkout", kind: "clone"})
    Ash.Seed.seed!(Reservation, %{work_item_id: item.id, checkout_id: checkout.id})

    plan = Workflow.create_plan!("Week 1", actor: actor)
    plan = Workflow.configure_plan!(plan, [entry(ticket)], 1, actor: actor)

    assert [%{work_items: [%{checkout_id: checkout_id}]}] = queue(plan, actor)
    assert checkout_id == checkout.id
  end

  test "prerequisites stay blocked until production evidence exists", %{actor: actor} do
    first = ticket("CORE-1", "First")
    second = ticket("CORE-2", "Second")
    work_item(first, "api", "merged")

    plan = Workflow.create_plan!("Week 1", actor: actor)

    plan =
      Workflow.configure_plan!(plan, [entry(first), entry(second, [first.id])], 1, actor: actor)

    assert [_, %{state: :waiting, reason: "dependency_unverified"}] = queue(plan, actor)
  end

  test "rejects duplicate, missing, circular, and archived selections", %{actor: actor} do
    first = ticket("CORE-1", "First")
    second = ticket("CORE-2", "Second")
    archived = ticket("CORE-3", "Archived", true)
    plan = Workflow.create_plan!("Week 1", actor: actor)

    for {entries, expected} <- [
          {[entry(first), entry(first)], "only appear once"},
          {[entry(first, [second.id])], "must be selected in this plan"},
          {[entry(first, [second.id]), entry(second, [first.id])], "cannot depend on itself"},
          {[entry(first, [first.id])], "cannot depend on itself"},
          {[entry(archived)], "no longer available"},
          {[%{ticket_id: Ecto.UUID.generate(), depends_on: []}], "no longer available"}
        ] do
      assert {:error, error} = Workflow.configure_plan(plan, entries, 1, actor: actor)
      assert message(error) =~ expected
    end

    assert Workflow.get_plan!(plan.id, actor: actor).entries == []
  end

  test "a ticket already in the plan may stay after it's archived", %{actor: actor} do
    first = ticket("CORE-1", "First")
    second = ticket("CORE-2", "Second")
    plan = Workflow.create_plan!("Week 1", actor: actor)
    plan = Workflow.configure_plan!(plan, [entry(first)], 1, actor: actor)
    Ash.update!(first, %{archived: true}, action: :set_archived)

    plan = Workflow.configure_plan!(plan, [entry(first), entry(second)], 2, actor: actor)
    assert [%{reason: "ticket_archived"}, %{reason: "choose_checkout"}] = queue(plan, actor)
  end

  test "a save from an older copy is refused", %{actor: actor} do
    first = ticket("CORE-1", "First")
    plan = Workflow.create_plan!("Week 1", actor: actor)
    loaded_twice = Workflow.get_plan!(plan.id, actor: actor)

    Workflow.configure_plan!(plan, [entry(first)], 1, actor: actor)

    # Another window still holds version 1, whether or not it reloaded the record.
    assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
             Workflow.configure_plan(loaded_twice, [], 1, actor: actor)

    fresh = Workflow.get_plan!(plan.id, actor: actor)

    assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
             Workflow.configure_plan(fresh, [], 1, actor: actor)

    assert [%{ticket_id: id}] = Workflow.get_plan!(plan.id, actor: actor).entries
    assert id == first.id
  end

  test "the RPC reports a stale save as stale_record, not an internal error" do
    error = Ash.Error.Changes.StaleRecord.exception(resource: "Plan", filter: %{version: 1})

    assert %{type: "stale_record", message: message} = AshTypescript.Rpc.Error.to_error(error)
    assert message =~ "Reload"
  end

  test "carrying a ticket into a new plan reuses its work items", %{actor: actor} do
    ticket = ticket("CORE-42", "Carry this")
    item = work_item(ticket, "api", "in_development")

    for name <- ~w(Previous Next) do
      plan = Workflow.create_plan!(name, actor: actor)
      plan = Workflow.configure_plan!(plan, [entry(ticket)], 1, actor: actor)
      assert [%{work_items: [%{id: id}]}] = queue(plan, actor)
      assert id == item.id
    end

    assert [%{id: id}] = Ash.read!(WorkItem)
    assert id == item.id
  end
end
