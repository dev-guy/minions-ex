defmodule Minions.DeleteTicketTest do
  use Minions.DataCase, async: false
  import Phoenix.ConnTest
  @endpoint MinionsWeb.Endpoint

  alias Minions.Workflow.{
    Actions,
    Commands,
    Event,
    PullRequest,
    Repository,
    Reservation,
    ReviewCycle,
    Store,
    Ticket,
    WorkItem,
    WorkItemTicket,
    WorkingDirectory
  }

  setup do
    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "delete@example.test"})
    ticket = ticket("DELETE-1")

    repository =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repository.id})

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/delete-ticket",
        kind: "clone",
        repository_id: repository.id
      })

    %{actor: actor, ticket: ticket, item: item, directory: directory}
  end

  test "deletes an unreserved ticket and its unshared workflow records", ctx do
    Store.create(Event, %{work_item_id: ctx.item.id, kind: "created"})
    Store.create(ReviewCycle, %{work_item_id: ctx.item.id, sequence: 1})

    Store.create(PullRequest, %{
      work_item_id: ctx.item.id,
      number: 1,
      url: "https://github.com/example/app/pull/1",
      state: "OPEN",
      head: "DELETE-1",
      head_sha: "abc"
    })

    assert {:ok, %{}} = delete_ticket(ctx.ticket, ctx.actor)

    for resource <- [Ticket, WorkItem, Event, ReviewCycle, PullRequest],
        do: assert(Store.all(resource) == [])

    assert Store.get(WorkingDirectory, ctx.directory.id)
    assert [_] = Store.all(Repository)
  end

  test "deletes tickets that have never had work items", ctx do
    unattached = ticket("DELETE-2")
    assert {:ok, %{}} = delete_ticket(unattached, ctx.actor)
    assert is_nil(Store.find(Ticket, id: unattached.id))
    assert Store.get(Ticket, ctx.ticket.id)
  end

  for released? <- [false, true] do
    @released released?
    test "rejects deletion with #{if released?, do: "past", else: "active"} reservations, including additional tickets",
         ctx do
      reservation =
        Store.create(Reservation, %{work_item_id: ctx.item.id, directory_id: ctx.directory.id})

      if @released, do: Store.update(reservation, %{released_at: Store.now()})
      extra = ticket("DELETE-2")
      Store.create(WorkItemTicket, %{ticket_id: extra.id, work_item_id: ctx.item.id})

      for ticket <- [ctx.ticket, extra] do
        assert {:error, %{code: "ticket_has_reservations"}} = delete_ticket(ticket, ctx.actor)
        assert Store.get(Ticket, ticket.id)
      end

      assert Store.get(WorkItem, ctx.item.id)
      assert [_] = Store.all(WorkItemTicket)
      assert [_] = Store.all(Reservation)
    end
  end

  test "a reservation on any work item prevents all deletion", ctx do
    other =
      Store.create(WorkItem, %{ticket_id: ctx.ticket.id, repository_id: ctx.item.repository_id})

    Store.create(Reservation, %{work_item_id: other.id, directory_id: ctx.directory.id})
    assert {:error, %{code: "ticket_has_reservations"}} = delete_ticket(ctx.ticket, ctx.actor)
    assert Store.get(WorkItem, ctx.item.id)
    assert Store.get(WorkItem, other.id)
    assert Store.get(Ticket, ctx.ticket.id)
  end

  test "deleting a primary ticket preserves shared unreserved work for remaining tickets", ctx do
    extra = ticket("DELETE-2")
    Store.create(WorkItemTicket, %{ticket_id: extra.id, work_item_id: ctx.item.id})
    event = Store.create(Event, %{work_item_id: ctx.item.id, kind: "created"})
    assert {:ok, %{}} = delete_ticket(ctx.ticket, ctx.actor)
    assert Store.get(WorkItem, ctx.item.id).ticket_id == extra.id
    assert Store.get(Event, event.id)
    assert Store.all(WorkItemTicket) == []
  end

  test "deleting an additional ticket preserves the primary ticket and work item", ctx do
    extra = ticket("DELETE-2")
    Store.create(WorkItemTicket, %{ticket_id: extra.id, work_item_id: ctx.item.id})
    assert {:ok, %{}} = delete_ticket(extra, ctx.actor)
    assert Store.get(WorkItem, ctx.item.id).ticket_id == ctx.ticket.id
    assert Store.get(Ticket, ctx.ticket.id)
    assert Store.all(WorkItemTicket) == []
  end

  test "delete command requires authentication", ctx do
    assert {:error, %Ash.Error.Forbidden{}} =
             Commands
             |> Ash.ActionInput.for_action(:delete_ticket, %{ticket_id: ctx.ticket.id})
             |> Ash.run_action()

    assert Store.get(Ticket, ctx.ticket.id)
  end

  test "authenticated RPC deletes an eligible ticket", ctx do
    {:ok, token, _} = AshAuthentication.Jwt.token_for_user(ctx.actor)
    user = Ash.Resource.put_metadata(ctx.actor, :token, token)

    conn =
      build_conn()
      |> Plug.Test.init_test_session(%{})
      |> AshAuthentication.Plug.Helpers.store_in_session(user)

    response =
      post(conn, "/rpc/run", %{action: "delete_ticket", input: %{ticketId: ctx.ticket.id}})

    assert %{"success" => true} = json_response(response, 200)
    assert is_nil(Store.find(Ticket, id: ctx.ticket.id))
  end

  defp delete_ticket(ticket, actor),
    do: Actions.run(:delete_ticket, %{ticket_id: ticket.id}, actor)

  defp ticket(identifier),
    do:
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: identifier,
        title: "Delete test"
      })
end
