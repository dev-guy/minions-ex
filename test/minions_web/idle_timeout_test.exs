defmodule MinionsWeb.IdleTimeoutTest do
  use MinionsWeb.ConnCase, async: false

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Minions.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "idle@example.test"})
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
    user = Ash.Resource.put_metadata(user, :token, token)

    conn =
      build_conn()
      |> init_test_session(%{})
      |> AshAuthentication.Plug.Helpers.store_in_session(user)

    %{conn: conn}
  end

  defp idle_for(conn, minutes),
    do:
      put_session(
        conn,
        "last_active_at",
        System.system_time(:millisecond) - minutes * 60 * 1000
      )

  defp rpc(conn), do: post(conn, "/rpc/run", %{action: "user_session"})

  defp signed_in(attrs) do
    user = Ash.Seed.seed!(Minions.Accounts.User, attrs)
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
    user = Ash.Resource.put_metadata(user, :token, token)

    build_conn()
    |> init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  test "each user's own idle timeout applies" do
    patient = signed_in(%{email: "patient@example.test", idle_timeout_minutes: 120})
    assert patient |> idle_for(90) |> rpc() |> Map.fetch!(:status) == 200

    strict = signed_in(%{email: "strict@example.test", idle_timeout_minutes: 5})
    assert strict |> idle_for(10) |> rpc() |> Map.fetch!(:status) == 401
  end

  test "a recently active session stays signed in", %{conn: conn} do
    assert conn |> idle_for(10) |> rpc() |> Map.fetch!(:status) == 200
  end

  test "an idle session is signed out and its token revoked", %{conn: conn} do
    expired = conn |> idle_for(40) |> rpc()
    assert expired.status == 401

    # The cookie no longer authenticates, even with fresh activity recorded.
    assert expired |> recycle() |> get(~p"/") |> redirected_to() == "/sign-in"
  end

  test "polling does not count as activity, but the activity ping does", %{conn: conn} do
    conn = idle_for(conn, 20)
    before = get_session(conn, "last_active_at")

    polled = rpc(conn)
    assert get_session(polled, "last_active_at") == before

    pinged = post(conn, "/session/activity")
    assert pinged.status == 204
    assert get_session(pinged, "last_active_at") > before
  end

  test "a page load counts as activity", %{conn: conn} do
    conn = idle_for(conn, 20)
    before = get_session(conn, "last_active_at")
    assert get_session(get(conn, ~p"/"), "last_active_at") > before
  end

  test "the activity ping requires a signed-in user" do
    assert build_conn() |> post("/session/activity") |> redirected_to() == "/sign-in"
  end
end
