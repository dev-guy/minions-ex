defmodule Minions.LinearTeamsTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.Linear
  alias Minions.Workflow.{Commands, Store, Ticket}

  setup do
    previous = Application.get_env(:minions, :linear_req_options, [])
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.put_env(:minions, :linear_req_options, previous) end)
    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "teams@example.test"})
    Linear.save_tokens(user, %{"access_token" => "teams-token"})
    %{user: user}
  end

  test "fetches every accessible team page live and sorts by prefix", %{user: user} do
    for {cursor, nodes, more, next} <- [
          {nil, [%{id: "rev", key: "PROJ", name: "Projects"}], true, "page-two"},
          {"page-two", [%{id: "grow", key: "GROW", name: "Growth"}], false, nil}
        ] do
      Req.Test.expect(__MODULE__, fn conn ->
        assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer teams-token"]
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        request = Jason.decode!(body)
        assert request["query"] =~ "teams(first: 100"
        assert request["variables"]["after"] == cursor

        Req.Test.json(conn, %{
          data: %{teams: %{nodes: nodes, pageInfo: %{hasNextPage: more, endCursor: next}}}
        })
      end)
    end

    assert {:ok, %{teams: [%{"key" => "GROW"}, %{"key" => "PROJ"}]}} =
             Commands
             |> Ash.ActionInput.for_action(:linear_teams, %{}, actor: user)
             |> Ash.run_action()

    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.json(conn, %{
        data: %{
          teams: %{
            nodes: [%{id: "inf", key: "INF", name: "Infrastructure"}],
            pageInfo: %{hasNextPage: false}
          }
        }
      })
    end)

    assert %{teams: [%{"key" => "INF"}]} = Linear.teams(user)
    assert Store.all(Ticket) == []
  end

  test "an optional prefix scopes tracked tickets and live search without changing the search term",
       %{user: user} do
    rev =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-2232",
        title: "Gearbox"
      })

    Store.create(Ticket, %{
      linear_id: Ash.UUID.generate(),
      identifier: "INF-2232",
      title: "Gearbox"
    })

    assert %{"nodes" => [%{"identifier" => "PROJ-2232"}]} =
             Linear.search(user, "gearbox", nil, "tracked", "PROJ")

    assert %{"nodes" => nodes} = Linear.search(user, "gearbox", nil, "tracked")
    assert length(nodes) == 2

    assert %{"nodes" => [%{"identifier" => "PROJ-2232"}]} =
             Linear.search(user, "PROJ-2232", nil, "tracked")

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)

      assert request["variables"] == %{
               "term" => "gearbox",
               "after" => "next",
               "filter" => %{"team" => %{"key" => %{"eq" => "PROJ"}}}
             }

      assert request["query"] =~ "filter: $filter"

      Req.Test.json(conn, %{
        data: %{
          searchIssues: %{
            nodes: [%{id: rev.linear_id, identifier: "PROJ-2232", title: "Gearbox"}],
            pageInfo: %{hasNextPage: false, endCursor: nil}
          }
        }
      })
    end)

    assert {:ok, %{"nodes" => [%{"identifier" => "PROJ-2232"}]}} =
             Commands
             |> Ash.ActionInput.for_action(
               :search_linear,
               %{term: "gearbox", source: "linear", after_cursor: "next", team_prefix: "PROJ"},
               actor: user
             )
             |> Ash.run_action()
  end

  test "team query failures are sanitized and invalid cursors do not loop", %{user: user} do
    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.json(conn, %{errors: [%{message: "private details"}]})
    end)

    assert {:error, error} =
             Commands
             |> Ash.ActionInput.for_action(:linear_teams, %{}, actor: user)
             |> Ash.run_action()

    refute Exception.message(error) =~ "private details"

    for _ <- 1..2 do
      Req.Test.expect(__MODULE__, fn conn ->
        Req.Test.json(conn, %{
          data: %{teams: %{nodes: [], pageInfo: %{hasNextPage: true, endCursor: "same"}}}
        })
      end)
    end

    assert_raise Minions.Workflow.Error, ~r/Could not load teams/, fn -> Linear.teams(user) end
  end
end
