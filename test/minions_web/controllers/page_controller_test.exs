defmodule MinionsWeb.PageControllerTest do
  use MinionsWeb.ConnCase, async: false

  test "dashboard requires a signed-in user", %{conn: conn} do
    assert conn |> get(~p"/") |> redirected_to() == "/sign-in"
  end

  test "a page path signs in first and then returns to that page", %{conn: conn} do
    conn = get(conn, "/settings/directories")
    assert redirected_to(conn) == "/sign-in"
    assert get_session(conn, :return_to) == "/settings/directories"
  end

  test "every app page path is served by the app" do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Minions.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "pages@example.test"})
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
    user = Ash.Resource.put_metadata(user, :token, token)

    for path <-
          ~w(/documents /workspace/tickets/REV-1 /tickets/search /checkouts/removed /directories/d1
             /pull-requests /sessions /settings/github /guide) do
      conn =
        build_conn()
        |> init_test_session(%{})
        |> AshAuthentication.Plug.Helpers.store_in_session(user)
        |> get(path)

      assert html_response(conn, 200) =~ ~s(id="app"), path
    end
  end

  test "unauthenticated RPC is rejected", %{conn: conn} do
    conn = post(conn, "/rpc/run", %{action: "user_session"})
    assert conn.status == 401
  end
end
