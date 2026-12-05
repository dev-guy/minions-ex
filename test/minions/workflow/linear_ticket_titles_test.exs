defmodule Minions.LinearTicketTitlesTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.Linear
  alias Minions.Workflow.{Commands, Store, Ticket}

  setup do
    previous = Application.get_env(:minions, :linear_req_options, [])
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.put_env(:minions, :linear_req_options, previous) end)
    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "titles@example.test"})
    %{user: user}
  end

  defp titles(user, identifiers) do
    Commands
    |> Ash.ActionInput.for_action(:linear_ticket_titles, %{identifiers: identifiers}, actor: user)
    |> Ash.run_action()
  end

  test "uses saved tickets and asks Linear only for the rest", %{user: user} do
    Linear.save_tokens(user, %{"access_token" => "titles-token"})

    Store.create(Ticket, %{
      linear_id: Ash.UUID.generate(),
      identifier: "CORE-1",
      title: "Saved title"
    })

    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      request = Jason.decode!(body)
      assert Enum.sort(Map.values(request["variables"])) == ["CORE-2", "CORE-3"]

      Req.Test.json(conn, %{
        data: %{t0: %{identifier: "CORE-2", title: "Remote title"}, t1: nil},
        errors: [%{message: "Entity not found"}]
      })
    end)

    assert {:ok, %{titles: %{"CORE-1" => "Saved title", "CORE-2" => "Remote title"} = found}} =
             titles(user, ["CORE-1", "CORE-2", "CORE-3"])

    refute Map.has_key?(found, "CORE-3")
    assert length(Store.all(Ticket)) == 1
  end

  test "skips Linear when every ticket is saved", %{user: user} do
    Store.create(Ticket, %{linear_id: Ash.UUID.generate(), identifier: "INF-9", title: "Here"})

    assert {:ok, %{titles: %{"INF-9" => "Here"}}} = titles(user, ["INF-9"])
  end

  test "returns saved titles when Linear isn't connected", %{user: user} do
    Store.create(Ticket, %{linear_id: Ash.UUID.generate(), identifier: "INF-9", title: "Here"})

    assert {:ok, %{titles: titles}} = titles(user, ["INF-9", "INF-10"])
    assert titles == %{"INF-9" => "Here"}
  end
end
