defmodule Minions.LinearSearchFiltersTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.Linear
  alias Minions.Workflow.{Commands, Store, Ticket}

  setup do
    previous = Application.get_env(:minions, :linear_req_options, [])
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.put_env(:minions, :linear_req_options, previous) end)
    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "filters@example.test"})
    Linear.save_tokens(user, %{"access_token" => "filters-token"})
    %{user: user}
  end

  test "combines multi-value fields and team with keywords and preserves pagination", %{
    user: user
  } do
    assignees = [Ash.UUID.generate(), Ash.UUID.generate()]
    cycles = [Ash.UUID.generate()]
    statuses = [Ash.UUID.generate(), Ash.UUID.generate()]

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)

      assert request["variables"] == %{
               "term" => "gearbox",
               "after" => "page-two",
               "filter" => %{
                 "team" => %{"key" => %{"eq" => "PROJ"}},
                 "assignee" => %{"id" => %{"in" => assignees}},
                 "cycle" => %{"id" => %{"in" => cycles}},
                 "state" => %{"id" => %{"in" => statuses}}
               }
             }

      Req.Test.json(conn, %{
        data: %{
          searchIssues: %{nodes: [], pageInfo: %{hasNextPage: true, endCursor: "page-three"}}
        }
      })
    end)

    assert {:ok, %{"pageInfo" => %{"endCursor" => "page-three"}}} =
             Commands
             |> Ash.ActionInput.for_action(
               :search_linear,
               %{
                 term: "gearbox",
                 source: "linear",
                 team_prefix: "PROJ",
                 after_cursor: "page-two",
                 assignee_ids: assignees,
                 cycle_ids: cycles,
                 status_ids: statuses
               },
               actor: user
             )
             |> Ash.run_action()
  end

  test "keyword and filter-only live results include assignee, cycle, and status", %{user: user} do
    for {term, field} <- [{"gearbox", "searchIssues"}, {"", "issues"}] do
      issue = %{
        "id" => Ash.UUID.generate(),
        "identifier" => "PROJ-13",
        "title" => "Gearbox",
        "url" => "https://linear.app/example/issue/PROJ-13",
        "assignee" => %{"name" => "Alex Smith", "displayName" => "Alex"},
        "cycle" => %{"name" => nil, "number" => 42},
        "state" => %{"name" => "In progress"}
      }

      Req.Test.expect(__MODULE__, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        query = Jason.decode!(body)["query"]
        assert query =~ "assignee { name displayName }"
        assert query =~ "cycle { name number }"
        assert query =~ "state { name }"

        Req.Test.json(conn, %{
          data: %{field => %{nodes: [issue], pageInfo: %{hasNextPage: false, endCursor: nil}}}
        })
      end)

      assert %{"nodes" => [result]} =
               Linear.search(user, term, nil, "linear", "PROJ")

      assert result["assignee"] == issue["assignee"]
      assert result["cycle"] == issue["cycle"]
      assert result["state"] == issue["state"]
    end
  end

  test "filter-only tracked search uses live metadata and includes only tracked IDs", %{
    user: user
  } do
    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-12",
        title: "Tracked"
      })

    state = Ash.UUID.generate()

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)
      assert request["query"] =~ "issues(first: 25"
      refute request["query"] =~ "searchIssues"

      assert request["variables"]["filter"] == %{
               "id" => %{"in" => [ticket.linear_id]},
               "state" => %{"id" => %{"in" => [state]}}
             }

      Req.Test.json(conn, %{
        data: %{
          issues: %{
            nodes: [%{id: ticket.linear_id, identifier: ticket.identifier}],
            pageInfo: %{hasNextPage: false, endCursor: nil}
          }
        }
      })
    end)

    assert {:ok, %{"nodes" => [%{"trackedTicketId" => tracked_id}]}} =
             Commands
             |> Ash.ActionInput.for_action(
               :search_linear,
               %{source: "tracked", status_ids: [state]},
               actor: user
             )
             |> Ash.run_action()

    assert tracked_id == ticket.id
  end

  test "loads all option pages scoped to team, using stable IDs for duplicate labels", %{
    user: user
  } do
    for {cursor, nodes, page} <- [
          {nil, [%{id: "one", name: "In progress", team: %{key: "PROJ"}}],
           %{hasNextPage: true, endCursor: "next"}},
          {"next", [%{id: "two", name: "In progress", team: %{key: "PROJ"}}],
           %{hasNextPage: false}}
        ] do
      Req.Test.expect(__MODULE__, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        request = Jason.decode!(body)
        assert request["query"] =~ "workflowStates(first: 100"

        assert request["variables"] == %{
                 "after" => cursor,
                 "filter" => %{"team" => %{"key" => %{"eq" => "PROJ"}}}
               }

        Req.Test.json(conn, %{data: %{workflowStates: %{nodes: nodes, pageInfo: page}}})
      end)
    end

    assert {:ok, %{options: options}} =
             Commands
             |> Ash.ActionInput.for_action(
               :linear_search_options,
               %{kind: "status", team_prefix: "PROJ"},
               actor: user
             )
             |> Ash.run_action()

    assert Enum.map(options, & &1.id) == ["one", "two"]
  end

  test "option errors and repeating cursors fail safely", %{user: user} do
    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.json(conn, %{errors: [%{message: "private credential details"}]})
    end)

    assert {:error, error} =
             Commands
             |> Ash.ActionInput.for_action(:linear_search_options, %{kind: "assignee"},
               actor: user
             )
             |> Ash.run_action()

    refute Exception.message(error) =~ "private credential details"

    for _ <- 1..2 do
      Req.Test.expect(__MODULE__, fn conn ->
        Req.Test.json(conn, %{
          data: %{cycles: %{nodes: [], pageInfo: %{hasNextPage: true, endCursor: "same"}}}
        })
      end)
    end

    assert_raise Minions.Workflow.Error, ~r/Could not load search filters/, fn ->
      Linear.search_options(user, "cycle", nil)
    end
  end

  test "empty searches require a criterion and tracked filtering with no tracked tickets stays empty",
       %{user: user} do
    assert {:error, _} =
             Commands
             |> Ash.ActionInput.for_action(:search_linear, %{}, actor: user)
             |> Ash.run_action()

    assert %{"nodes" => [], "pageInfo" => %{"hasNextPage" => false}} =
             Linear.search(user, "", nil, "tracked", nil, %{assignee_ids: [Ash.UUID.generate()]})
  end

  test "multiple teams scope keyword searches locally and filter-only searches in Linear", %{
    user: user
  } do
    for prefix <- ["PROJ", "GROW", "INF"] do
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "#{prefix}-9",
        title: "Gearbox"
      })
    end

    assert %{"nodes" => nodes} =
             Linear.search(user, "Gearbox", nil, "tracked", nil, %{
               team_prefixes: ["PROJ", "GROW"]
             })

    assert Enum.sort(Enum.map(nodes, & &1["identifier"])) == ["GROW-9", "PROJ-9"]

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)

      assert request["variables"]["filter"] == %{
               "team" => %{"key" => %{"in" => ["PROJ", "GROW"]}}
             }

      Req.Test.json(conn, %{
        data: %{issues: %{nodes: [], pageInfo: %{hasNextPage: false, endCursor: nil}}}
      })
    end)

    assert {:ok, %{"nodes" => []}} =
             Commands
             |> Ash.ActionInput.for_action(
               :search_linear,
               %{source: "linear", team_prefixes: ["PROJ", "GROW"]},
               actor: user
             )
             |> Ash.run_action()
  end

  test "cycle and status choices scope to every selected team", %{user: user} do
    for {kind, field} <- [{"cycle", "cycles"}, {"status", "workflowStates"}] do
      Req.Test.expect(__MODULE__, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        request = Jason.decode!(body)

        assert request["variables"]["filter"] == %{
                 "team" => %{"key" => %{"in" => ["PROJ", "GROW"]}}
               }

        Req.Test.json(conn, %{data: %{field => %{nodes: [], pageInfo: %{hasNextPage: false}}}})
      end)

      assert {:ok, %{options: []}} =
               Commands
               |> Ash.ActionInput.for_action(
                 :linear_search_options,
                 %{kind: kind, team_prefixes: ["PROJ", "GROW"]},
                 actor: user
               )
               |> Ash.run_action()
    end
  end
end
