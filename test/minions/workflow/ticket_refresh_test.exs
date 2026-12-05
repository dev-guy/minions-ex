defmodule Minions.TicketRefreshTest do
  use Minions.DataCase, async: false

  alias Minions.Integrations.{Linear, SyncWorker, TicketRefresh}
  alias Minions.Workflow.{RefreshSettings, Store, Ticket}

  setup do
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.delete_env(:minions, :linear_req_options) end)
    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "ticket-refresh@example.test"})
    Linear.save_tokens(user, %{"access_token" => "test-token"})
    :ok
  end

  test "background job refreshes only stale incomplete tracked snapshots, including description" do
    stale = DateTime.add(DateTime.utc_now(), -901)
    active = ticket("ACTIVE-1", %{synced_at: stale})
    recent = ticket("RECENT-1", %{synced_at: DateTime.utc_now()})
    done = ticket("DONE-1", %{linear_state_type: "completed", synced_at: stale})
    canceled = ticket("CANCELED-1", %{linear_state_type: "canceled", synced_at: stale})
    legacy = ticket("LEGACY-1", %{linear_status: "Done", synced_at: stale})

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)
      assert request["variables"]["id"] == active.linear_id
      assert request["query"] =~ "description"
      assert request["query"] =~ "state { name type }"

      Req.Test.json(conn, %{
        data: %{
          issue: %{
            id: active.linear_id,
            identifier: active.identifier,
            title: "Updated title",
            description: "Updated description",
            state: %{name: "Shipped", type: "completed"},
            assignee: %{displayName: "New assignee"},
            cycle: %{number: 42}
          }
        }
      })
    end)

    assert :ok = SyncWorker.perform(%Oban.Job{args: %{"kind" => "tracked_tickets"}})
    updated = Ash.get!(Ticket, active.id)
    assert updated.title == "Updated title"
    assert updated.description == "Updated description"
    assert updated.assignee == "New assignee"
    assert updated.cycle == "Cycle 42"
    assert updated.linear_status == "Shipped"
    assert updated.linear_state_type == "completed"

    for skipped <- [recent, done, canceled, legacy] do
      assert Ash.get!(Ticket, skipped.id).synced_at == skipped.synced_at
    end

    assert length(Ash.read!(Ticket)) == 5

    # A custom terminal state must stay excluded even after it becomes stale.
    Store.update(recent, %{linear_state_type: "completed"})
    Req.Test.stub(__MODULE__, fn _ -> flunk("completed tickets must not refresh") end)
    assert {:ok, _} = TicketRefresh.sync(DateTime.add(DateTime.utc_now(), 3600))
  end

  test "saved interval controls freshness and failed refresh preserves snapshot" do
    ticket = ticket("FAIL-1", %{synced_at: DateTime.add(DateTime.utc_now(), -120)})
    Req.Test.stub(__MODULE__, fn _ -> flunk("fresh tickets must not refresh") end)
    assert {:ok, _} = TicketRefresh.sync()
    assert {:ok, _} = RefreshSettings.save(%{ticket_minutes: 1})
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 503, "unavailable") end)
    assert {:error, _} = TicketRefresh.sync()
    assert Ash.get!(Ticket, ticket.id).synced_at == ticket.synced_at
    assert Ash.get!(Ticket, ticket.id).title == ticket.title
  end

  test "without connections no tickets are fetched" do
    for connection <- Ash.read!(Minions.Workflow.LinearConnection, authorize?: false) do
      Repo.delete!(connection)
    end

    ticket("OFFLINE-1", %{})
    Req.Test.stub(__MODULE__, fn _ -> flunk("no connection") end)
    assert {:ok, _} = TicketRefresh.sync()
  end

  defp ticket(identifier, attrs) do
    Store.create(
      Ticket,
      Map.merge(
        %{
          linear_id: Ash.UUID.generate(),
          identifier: identifier,
          title: "Saved title",
          linear_status: "In Progress"
        },
        attrs
      )
    )
  end
end
