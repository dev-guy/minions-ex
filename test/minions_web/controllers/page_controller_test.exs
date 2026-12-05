defmodule MinionsWeb.PageControllerTest do
  use MinionsWeb.ConnCase

  test "dashboard requires a signed-in user", %{conn: conn} do
    assert conn |> get(~p"/") |> redirected_to() == "/sign-in"
  end

  test "unauthenticated RPC is rejected", %{conn: conn} do
    conn = post(conn, "/rpc/run", %{action: "user_session"})
    assert conn.status == 401
  end
end
