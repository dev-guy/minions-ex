defmodule MinionsWeb.CSRFProtectionTest do
  use MinionsWeb.ConnCase, async: true

  defp stale_token_post(path, params \\ %{}) do
    build_conn()
    |> put_private(:plug_skip_csrf_protection, false)
    |> init_test_session(%{"_csrf_token" => "session-token-in-the-cookie!"})
    |> post(path, Map.put(params, "_csrf_token", "stale-token-from-another-tab"))
  end

  test "a stale token on sign-in sends the browser back to the sign-in page" do
    conn = stale_token_post("/auth/user/password/sign_in")

    assert redirected_to(conn) == "/sign-in"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "another tab"
  end

  test "a stale token on sign-out sends the browser back to the sign-in page" do
    assert "/sign-out" |> stale_token_post(%{"_method" => "delete"}) |> redirected_to() ==
             "/sign-in"
  end

  test "a stale token elsewhere still raises" do
    assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
      stale_token_post("/users")
    end
  end
end
