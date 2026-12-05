defmodule Minions.WorkItemTicketsTest do
  use Minions.DataCase, async: false
  import Phoenix.ConnTest
  @endpoint MinionsWeb.Endpoint

  alias Minions.Workflow.{
    Actions,
    Event,
    PullRequest,
    Repository,
    Reservation,
    Store,
    Ticket,
    WorkItem,
    WorkItemTicket,
    WorkingDirectory
  }

  setup do
    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "tickets@example.test"})
    primary = ticket("TEST-1")
    extra = ticket("TEST-2")

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item =
      Store.create(WorkItem, %{
        ticket_id: primary.id,
        repository_id: repo.id,
        branch: primary.identifier
      })

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/multiple-tickets",
        kind: "clone",
        repository_id: repo.id
      })

    reservation = Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    pr =
      Store.create(PullRequest, %{
        work_item_id: item.id,
        number: 42,
        url: "https://github.com/example/app/pull/42",
        state: "OPEN",
        head: primary.identifier,
        head_sha: "abc"
      })

    %{actor: actor, primary: primary, extra: extra, item: item, reservation: reservation, pr: pr}
  end

  test "adding tickets shares the existing work, reservation and PR and is idempotent", ctx do
    for _ <- 1..2 do
      assert {:ok, %{}} = add(ctx)

      assert {:ok, %{}} =
               Actions.run(
                 :add_work_item_ticket,
                 %{work_item_id: ctx.item.id, issue_id: ctx.primary.linear_id},
                 ctx.actor
               )
    end

    assert [%{ticket_id: extra_id}] = Store.all(WorkItemTicket)
    assert extra_id == ctx.extra.id
    assert [%{id: item_id}] = Store.all(WorkItem)
    assert item_id == ctx.item.id
    assert_unchanged(ctx.item)
    assert_unchanged(ctx.reservation)
    assert_unchanged(ctx.pr)
    assert [%{kind: "ticket_added", actor: actor_id}] = Store.all(Event)
    assert actor_id == ctx.actor.id
    assert [%{id: ^extra_id}] = Ash.load!(ctx.item, :additional_tickets).additional_tickets
    assert [%{id: ^item_id}] = Ash.load!(ctx.extra, :additional_work_items).additional_work_items
  end

  test "additional tickets follow the shared workflow filter and helper context", ctx do
    assert {:ok, _} = add(ctx)
    Store.update(ctx.item, %{status: "in_development"})

    page =
      Ticket
      |> Ash.Query.for_read(:list, %{workflow_status: "in_development"})
      |> Ash.read!(page: [limit: 25, count: true])

    assert page.count == 2

    assert MapSet.new(Enum.map(page.results, & &1.id)) ==
             MapSet.new([ctx.primary.id, ctx.extra.id])

    assert {:ok, %{text: text}} = Actions.run(:development_helper, %{work_item_id: ctx.item.id})
    assert text =~ "TEST-1: Title for TEST-1"
    assert text =~ "TEST-2: Title for TEST-2"
    assert text =~ "Primary ticket: TEST-1"
    assert text =~ "Branch: TEST-1"
  end

  test "removing an additional ticket preserves its snapshot and the primary ticket", ctx do
    assert {:ok, _} = add(ctx)
    args = %{work_item_id: ctx.item.id, ticket_id: ctx.extra.id}
    assert {:ok, _} = Actions.run(:remove_work_item_ticket, args, ctx.actor)
    assert {:ok, _} = Actions.run(:remove_work_item_ticket, args, ctx.actor)
    assert Store.all(WorkItemTicket) == []
    assert Store.get(Ticket, ctx.extra.id).id == ctx.extra.id
    assert_unchanged(ctx.item)
    assert_unchanged(ctx.pr)
    assert_unchanged(ctx.reservation)

    assert {:error, %{code: "primary_ticket"}} =
             Actions.run(:remove_work_item_ticket, %{args | ticket_id: ctx.primary.id}, ctx.actor)

    assert Enum.count(Store.all(Event), &(&1.kind == "ticket_removed")) == 1
  end

  test "an additional ticket can become primary, keeping the former primary", ctx do
    assert {:ok, _} = add(ctx)
    args = %{work_item_id: ctx.item.id, issue_id: ctx.extra.linear_id}
    assert {:ok, _} = Actions.run(:set_primary_work_item_ticket, args, ctx.actor)
    assert {:ok, _} = Actions.run(:set_primary_work_item_ticket, args, ctx.actor)

    item = Store.get(WorkItem, ctx.item.id)
    assert item.ticket_id == ctx.extra.id
    assert item.branch == ctx.item.branch
    assert [%{id: id}] = Ash.load!(item, :additional_tickets).additional_tickets
    assert id == ctx.primary.id
    assert_unchanged(ctx.pr)
    assert_unchanged(ctx.reservation)
    assert Enum.count(Store.all(Event), &(&1.kind == "primary_ticket_changed")) == 1

    assert {:ok, _} =
             Actions.run(
               :set_primary_work_item_ticket,
               %{args | issue_id: ctx.primary.linear_id},
               ctx.actor
             )

    assert Store.get(WorkItem, ctx.item.id).ticket_id == ctx.primary.id
  end

  test "a ticket not yet on the work item is added and made primary", ctx do
    other = ticket("TEST-9")

    assert {:ok, _} =
             Actions.run(
               :set_primary_work_item_ticket,
               %{work_item_id: ctx.item.id, issue_id: other.linear_id},
               ctx.actor
             )

    item = Store.get(WorkItem, ctx.item.id)
    assert item.ticket_id == other.id
    assert [%{id: id}] = Ash.load!(item, :additional_tickets).additional_tickets
    assert id == ctx.primary.id
    assert_unchanged(ctx.pr)
    assert_unchanged(ctx.reservation)
  end

  test "ticket links and history survive release", ctx do
    assert {:ok, _} = add(ctx)
    assert {:ok, _} = Actions.run(:release_directory, %{work_item_id: ctx.item.id}, ctx.actor)
    assert [%{id: id}] = Ash.load!(ctx.item, :additional_tickets).additional_tickets
    assert id == ctx.extra.id
    assert Store.get(Reservation, ctx.reservation.id).released_at
  end

  test "database rejects duplicate additional ticket links", ctx do
    assert {:ok, _} = add(ctx)

    assert_raise Ash.Error.Invalid, fn ->
      Store.create(WorkItemTicket, %{work_item_id: ctx.item.id, ticket_id: ctx.extra.id})
    end
  end

  test "fetches and tracks a new additional ticket from Linear", ctx do
    Minions.Integrations.Linear.save_tokens(ctx.actor, %{"access_token" => "user-token"})
    previous = Application.get_env(:minions, :linear_req_options, [])
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.put_env(:minions, :linear_req_options, previous) end)
    issue_id = Ash.UUID.generate()

    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer user-token"]
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["variables"]["id"] == issue_id

      Req.Test.json(conn, %{
        data: %{
          issue: %{
            id: issue_id,
            identifier: "TEST-3",
            title: "From Linear",
            url: "https://linear.app/test/issue/TEST-3",
            state: %{name: "Todo"}
          }
        }
      })
    end)

    assert {:ok, _} =
             Actions.run(
               :add_work_item_ticket,
               %{work_item_id: ctx.item.id, issue_id: issue_id},
               ctx.actor
             )

    assert [%{identifier: "TEST-3"}] = Ash.load!(ctx.item, :additional_tickets).additional_tickets
    assert Store.get(WorkItem, ctx.item.id).ticket_id == ctx.primary.id
  end

  test "ticket-management commands require authentication", ctx do
    for {action, args} <- [
          {:add_work_item_ticket, %{work_item_id: ctx.item.id, issue_id: ctx.extra.linear_id}},
          {:remove_work_item_ticket, %{work_item_id: ctx.item.id, ticket_id: ctx.extra.id}},
          {:set_primary_work_item_ticket,
           %{work_item_id: ctx.item.id, issue_id: ctx.extra.linear_id}}
        ] do
      assert {:error, %Ash.Error.Forbidden{}} =
               Minions.Workflow.Commands
               |> Ash.ActionInput.for_action(action, args)
               |> Ash.run_action()
    end
  end

  test "RPC adds, loads, and removes additional tickets", ctx do
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(ctx.actor)
    user = Ash.Resource.put_metadata(ctx.actor, :token, token)

    conn =
      build_conn()
      |> Plug.Test.init_test_session(%{})
      |> AshAuthentication.Plug.Helpers.store_in_session(user)

    response =
      post(conn, "/rpc/run", %{
        action: "add_work_item_ticket",
        input: %{workItemId: ctx.item.id, issueId: ctx.extra.linear_id}
      })

    assert %{"success" => true} = json_response(response, 200)

    response =
      post(recycle(response), "/rpc/run", %{
        action: "list_work_items",
        fields: ["id", "ticketId", %{additionalTickets: ["id", "identifier"]}]
      })

    assert %{"success" => true, "data" => [item]} = json_response(response, 200)
    assert item["ticketId"] == ctx.primary.id

    assert item["additionalTickets"] == [
             %{"id" => ctx.extra.id, "identifier" => ctx.extra.identifier}
           ]

    response =
      post(recycle(response), "/rpc/run", %{
        action: "remove_work_item_ticket",
        input: %{workItemId: ctx.item.id, ticketId: ctx.extra.id}
      })

    assert %{"success" => true} = json_response(response, 200)
    assert Store.all(WorkItemTicket) == []
  end

  defp assert_unchanged(record) do
    keys = Enum.map(Ash.Resource.Info.attributes(record.__struct__), & &1.name)
    assert Map.take(Store.get(record.__struct__, record.id), keys) == Map.take(record, keys)
  end

  defp add(ctx),
    do:
      Actions.run(
        :add_work_item_ticket,
        %{work_item_id: ctx.item.id, issue_id: ctx.extra.linear_id},
        ctx.actor
      )

  defp ticket(identifier) do
    Store.create(Ticket, %{
      linear_id: Ash.UUID.generate(),
      identifier: identifier,
      title: "Title for #{identifier}",
      url: "https://linear.app/test/issue/#{identifier}"
    })
  end
end
