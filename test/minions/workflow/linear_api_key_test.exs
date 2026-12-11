defmodule Minions.LinearApiKeyTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.Linear
  alias Minions.Workflow.LinearConnection
  require Ash.Query

  setup do
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.delete_env(:minions, :linear_req_options) end)

    Req.Test.stub(__MODULE__, fn conn ->
      Req.Test.json(conn, %{data: %{viewer: %{id: "linear-user"}}})
    end)

    %{
      alice: Ash.Seed.seed!(Minions.Accounts.User, %{email: "alice@example.test"}),
      bob: Ash.Seed.seed!(Minions.Accounts.User, %{email: "bob@example.test"})
    }
  end

  test "first-page search action accepts an omitted cursor and queries Linear", %{alice: alice} do
    Linear.save_tokens(alice, %{"access_token" => "search-token"})

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["variables"] == %{"term" => "PROJ-970", "after" => nil}

      Req.Test.json(conn, %{
        data: %{
          searchIssues: %{
            nodes: [%{id: Ash.UUID.generate(), identifier: "PROJ-970", title: "Found ticket"}],
            pageInfo: %{hasNextPage: false, endCursor: nil}
          }
        }
      })
    end)

    assert {:ok, result} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:search_linear, %{term: "PROJ-970"}, actor: alice)
             |> Ash.run_action()

    assert result["source"] == "linear"
    assert [%{"identifier" => "PROJ-970"}] = result["nodes"]
  end

  test "explicit refresh updates the saved Linear snapshot without changing local work", %{
    alice: alice
  } do
    Linear.configure_api_key(alice, "refresh-key")
    linear_id = Ash.UUID.generate()

    ticket =
      Minions.Workflow.Store.create(Minions.Workflow.Ticket, %{
        linear_id: linear_id,
        identifier: "PROJ-970",
        title: "Old title",
        archived: true,
        linear_status: "Todo"
      })

    repository =
      Minions.Workflow.Store.create(Minions.Workflow.Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item =
      Minions.Workflow.Store.create(Minions.Workflow.WorkItem, %{
        ticket_id: ticket.id,
        repository_id: repository.id,
        status: "awaiting_testing",
        priority: 2
      })

    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["refresh-key"]
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["variables"]["id"] == linear_id

      Req.Test.json(conn, %{
        data: %{
          issue: %{
            id: linear_id,
            identifier: "PROJ-970",
            title: "Current title",
            assignee: %{name: "Alice", displayName: "alice"},
            createdAt: "2026-01-01T12:00:00.000Z",
            cycle: %{name: "Release cycle", number: 15},
            description: "Current details",
            url: "https://linear.app/example/issue/PROJ-970",
            state: %{name: "In Review"}
          }
        }
      })
    end)

    assert {:ok, %{id: id}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:refresh_linear_ticket, %{ticket_id: ticket.id},
               actor: alice
             )
             |> Ash.run_action()

    assert id == ticket.id
    updated = Ash.get!(Minions.Workflow.Ticket, ticket.id)
    assert updated.archived
    assert updated.assignee == "alice"
    assert updated.cycle == "Release cycle"
    assert updated.linear_created_at == ~U[2026-01-01 12:00:00.000000Z]
    assert updated.linear_status == "In Review"
    assert updated.title == "Current title"
    assert updated.description == "Current details"
    assert updated.synced_at
    local = Ash.get!(Minions.Workflow.WorkItem, item.id)
    assert local.status == "awaiting_testing"
    assert local.priority == 2

    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 503, "upstream failure") end)

    assert {:error, _} =
             Minions.Workflow.Actions.run(:refresh_linear_ticket, %{ticket_id: ticket.id}, alice)

    assert Ash.get!(Minions.Workflow.Ticket, ticket.id).synced_at == updated.synced_at
    assert Ash.get!(Minions.Workflow.Ticket, ticket.id).linear_status == "In Review"
  end

  test "cycle snapshots fall back to cycle numbers and clear when removed", %{alice: alice} do
    Linear.configure_api_key(alice, "cycle-key")

    issue = %{
      "id" => Ash.UUID.generate(),
      "identifier" => "CYCLE-1",
      "title" => "Cycle snapshot",
      "cycle" => %{"name" => nil, "number" => 15}
    }

    ticket = Linear.track_issue(issue)
    assert ticket.cycle == "Cycle 15"

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["query"] =~ "cycle { name number }"
      Req.Test.json(conn, %{data: %{issue: Map.put(issue, "cycle", nil)}})
    end)

    Linear.refresh_ticket(alice, ticket.id)
    assert is_nil(Ash.get!(Minions.Workflow.Ticket, ticket.id).cycle)
  end

  test "search returns cached tickets without requiring Linear credentials", %{alice: alice} do
    ticket =
      Minions.Workflow.Store.create(Minions.Workflow.Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "CACHE-1",
        title: "Cached ticket"
      })

    result = Linear.search(alice, "CACHE-1")
    assert result["source"] == "cache"
    assert [%{"id" => id}] = result["nodes"]
    assert id == ticket.linear_id
    assert Linear.track(alice, ticket.linear_id) == %{id: ticket.id}
    assert Linear.connection(alice) == nil
  end

  test "tracked-only searches return local IDs and never need Linear credentials", %{alice: alice} do
    ticket =
      Minions.Workflow.Store.create(Minions.Workflow.Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-950",
        title: "Already tracked"
      })

    assert {:ok, result} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:search_linear, %{term: "proj-950", source: "tracked"},
               actor: alice
             )
             |> Ash.run_action()

    assert [%{"trackedTicketId" => tracked_id}] = result["nodes"]
    assert tracked_id == ticket.id

    assert %{"nodes" => [], "source" => "cache"} =
             Linear.search(alice, "NO-MATCH-999", nil, "tracked")

    assert Linear.connection(alice) == nil
  end

  test "live searches bypass matching tracked tickets and preserve remote pagination", %{
    alice: alice
  } do
    Linear.save_tokens(alice, %{"access_token" => "search-token"})

    ticket =
      Minions.Workflow.Store.create(Minions.Workflow.Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-950",
        title: "Cached title",
        archived: true
      })

    new_id = Ash.UUID.generate()

    for cursor <- [nil, "next-page"] do
      Req.Test.expect(__MODULE__, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert Jason.decode!(body)["variables"] == %{"term" => "PROJ-950", "after" => cursor}

        Req.Test.json(conn, %{
          data: %{
            searchIssues: %{
              nodes: [
                %{id: ticket.linear_id, identifier: "PROJ-950", title: "Live title"},
                %{id: new_id, identifier: "PROJ-951", title: "New ticket"}
              ],
              pageInfo: %{hasNextPage: true, endCursor: "next-page"}
            }
          }
        })
      end)

      assert {:ok, result} =
               Minions.Workflow.Commands
               |> Ash.ActionInput.for_action(
                 :search_linear,
                 %{term: "PROJ-950", source: "linear", after_cursor: cursor},
                 actor: alice
               )
               |> Ash.run_action()

      assert result["source"] == "linear"
      assert result["pageInfo"] == %{"hasNextPage" => true, "endCursor" => "next-page"}
      assert [tracked, untracked] = result["nodes"]
      assert tracked["trackedTicketId"] == ticket.id
      assert tracked["trackedArchived"] == true
      assert tracked["title"] == "Live title"
      assert untracked["trackedTicketId"] == nil
      assert untracked["trackedArchived"] == false
    end

    assert Ash.get!(Minions.Workflow.Ticket, ticket.id).title == "Cached title"
  end

  test "keys are encrypted, private, and search uses each user's raw key", %{
    alice: alice,
    bob: bob
  } do
    Linear.configure_api_key(alice, "alice-key")
    Linear.configure_api_key(bob, "bob-key")
    %{rows: rows} = Minions.Repo.query!("SELECT encrypted_api_key FROM linear_connections")
    assert length(rows) == 2

    for [ciphertext] <- rows do
      refute String.contains?(ciphertext, "alice-key")
      refute String.contains?(ciphertext, "bob-key")
    end

    assert [] ==
             LinearConnection |> Ash.Query.filter(user_id == ^alice.id) |> Ash.read!(actor: bob)

    assert Ash.read!(LinearConnection) == []
    refute Jason.encode!(Linear.session(alice)) =~ "alice-key"
    assert Linear.session(alice).linear.auth_type == "api_key"

    for {user, key} <- [{alice, "alice-key"}, {bob, "bob-key"}] do
      Req.Test.expect(__MODULE__, fn conn ->
        assert Plug.Conn.get_req_header(conn, "authorization") == [key]

        Req.Test.json(conn, %{
          data: %{searchIssues: %{nodes: [], pageInfo: %{hasNextPage: false}}}
        })
      end)

      assert Linear.search(user, "ticket") == %{
               "source" => "linear",
               "nodes" => [],
               "pageInfo" => %{"hasNextPage" => false}
             }
    end
  end

  test "invalid key preserves the current connection and returns a sanitized error", %{
    alice: alice
  } do
    Linear.save_tokens(alice, %{"access_token" => "existing", "refresh_token" => "refresh"})

    Req.Test.stub(__MODULE__, fn conn ->
      Plug.Conn.send_resp(conn, 401, "sensitive upstream body")
    end)

    assert_raise Minions.Workflow.Error, ~r/Could not verify this key/, fn ->
      Linear.configure_api_key(alice, "invalid")
    end

    assert Linear.connection(alice).auth_type == "oauth"
    assert Linear.connection(alice).access_token == "existing"
  end

  test "switching methods clears old credentials and leaves other users unchanged", %{
    alice: alice,
    bob: bob
  } do
    Linear.save_tokens(alice, %{"access_token" => "old", "refresh_token" => "old-refresh"})
    Linear.save_tokens(bob, %{"access_token" => "bob-oauth"})
    Linear.configure_api_key(alice, "new-key")
    c = Linear.connection(alice)
    assert c.auth_type == "api_key"
    assert c.access_token == nil
    assert c.refresh_token == nil
    assert c.expires_at == nil
    assert Ash.load!(c, :api_key, actor: alice).api_key == "new-key"
    Linear.save_tokens(alice, %{"access_token" => "new-oauth", "refresh_token" => "new-refresh"})
    c = Linear.connection(alice)
    assert c.auth_type == "oauth"
    assert Ash.load!(c, :api_key, actor: alice).api_key == nil
    assert Linear.connection(bob).access_token == "bob-oauth"

    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer new-oauth"]
      Req.Test.json(conn, %{data: %{searchIssues: %{nodes: [], pageInfo: %{hasNextPage: false}}}})
    end)

    assert Linear.search(alice, "ticket") == %{
             "source" => "linear",
             "nodes" => [],
             "pageInfo" => %{"hasNextPage" => false}
           }
  end

  test "search is ephemeral, tracking is explicit and queued sync jobs do nothing", %{
    alice: alice
  } do
    Linear.configure_api_key(alice, "key")

    issue = %{
      "id" => Ash.UUID.generate(),
      "identifier" => "TEST-123",
      "title" => "Find me",
      "description" => "Details",
      "url" => "https://linear.app/test/issue/TEST-123",
      "state" => %{"name" => "Todo"}
    }

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)
      assert request["variables"] == %{"term" => "Find", "after" => "cursor"}
      assert request["query"] =~ "searchIssues"

      Req.Test.json(conn, %{
        data: %{searchIssues: %{nodes: [issue], pageInfo: %{hasNextPage: false}}}
      })
    end)

    assert Linear.search(alice, "Find", "cursor")["nodes"] ==
             [issue |> Map.put("trackedTicketId", nil) |> Map.put("trackedArchived", false)]

    assert Ash.read!(Minions.Workflow.Ticket) == []

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["variables"]["id"] == issue["id"]
      Req.Test.json(conn, %{data: %{issue: issue}})
    end)

    assert %{id: id} = Linear.track(alice, issue["id"])
    Ash.get!(Minions.Workflow.Ticket, id) |> Ash.update!(%{title: "Existing snapshot"})
    assert Linear.track(alice, issue["id"]) == %{id: id}
    assert [ticket] = Ash.read!(Minions.Workflow.Ticket)
    assert ticket.description == "Details"
    assert ticket.title == "Existing snapshot"

    assert :ok ==
             Minions.Integrations.SyncWorker.perform(%Oban.Job{
               args: %{"kind" => "linear", "user_id" => alice.id}
             })

    assert :ok == Minions.Integrations.SyncWorker.perform(%Oban.Job{args: %{"kind" => "linear"}})
  end

  test "search results and tracked tickets carry the parent of a sub-issue", %{alice: alice} do
    Linear.configure_api_key(alice, "key")

    issue = %{
      "id" => Ash.UUID.generate(),
      "identifier" => "TEST-124",
      "title" => "Child work",
      "url" => "https://linear.app/test/issue/TEST-124",
      "state" => %{"name" => "Todo"},
      "parent" => %{
        "identifier" => "TEST-100",
        "title" => "Parent work",
        "url" => "https://linear.app/test/issue/TEST-100"
      }
    }

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["query"] =~ "parent { identifier title url }"

      Req.Test.json(conn, %{
        data: %{searchIssues: %{nodes: [issue], pageInfo: %{hasNextPage: false}}}
      })
    end)

    assert [%{"parent" => %{"identifier" => "TEST-100"}}] =
             Linear.search(alice, "Child", nil, "linear")["nodes"]

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["query"] =~ "parent { identifier title }"
      Req.Test.json(conn, %{data: %{issue: issue}})
    end)

    Linear.track(alice, issue["id"])

    assert [
             %{
               "identifier" => "TEST-124",
               "parent" => %{"identifier" => "TEST-100", "title" => "Parent work"}
             }
           ] = Linear.search(alice, "TEST-124", nil, "tracked")["nodes"]
  end
end
