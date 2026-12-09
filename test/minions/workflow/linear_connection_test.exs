defmodule Minions.LinearConnectionTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.Linear
  alias Minions.Workflow.LinearConnection
  require Ash.Query

  setup do
    previous = Application.get_env(:minions, :linear_req_options, [])
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.put_env(:minions, :linear_req_options, previous) end)
    alice = Ash.Seed.seed!(Minions.Accounts.User, %{email: "alice@example.test"})
    bob = Ash.Seed.seed!(Minions.Accounts.User, %{email: "bob@example.test"})
    %{alice: alice, bob: bob}
  end

  test "tokens are encrypted separately for each user and cannot be read by another user", %{
    alice: alice,
    bob: bob
  } do
    a =
      Linear.save_tokens(alice, %{
        "access_token" => "alice-access",
        "refresh_token" => "alice-refresh",
        "expires_in" => 3600
      })

    b =
      Linear.save_tokens(bob, %{
        "access_token" => "bob-access",
        "refresh_token" => "bob-refresh",
        "expires_in" => 3600
      })

    assert a.user_id == alice.id
    assert b.user_id == bob.id
    assert Linear.connection(alice).access_token == "alice-access"
    assert Linear.connection(bob).access_token == "bob-access"

    assert [] ==
             LinearConnection |> Ash.Query.filter(user_id == ^alice.id) |> Ash.read!(actor: bob)

    assert Ash.read!(LinearConnection) == []

    %{rows: rows} =
      Minions.Repo.query!(
        "SELECT encrypted_access_token, encrypted_refresh_token FROM linear_connections"
      )

    assert length(rows) == 2

    for row <- rows, value <- row do
      refute value in ["alice-access", "bob-access", "alice-refresh", "bob-refresh"]
    end

    session = Jason.encode!(Linear.session(alice))
    refute session =~ "alice-access"
    refute session =~ "alice-refresh"
  end

  test "refreshing one user's tokens leaves another user's connection untouched", %{
    alice: alice,
    bob: bob
  } do
    Linear.save_tokens(alice, %{"access_token" => "a1", "refresh_token" => "ar1"})
    Linear.save_tokens(bob, %{"access_token" => "b1", "refresh_token" => "br1"})
    Linear.save_tokens(alice, %{"access_token" => "a2", "refresh_token" => "ar2"})
    assert Linear.connection(alice).refresh_token == "ar2"
    assert Linear.connection(bob).access_token == "b1"
    assert length(Ash.read!(LinearConnection, authorize?: false)) == 2
  end

  test "OAuth callback is rejected if the signed-in user changed", %{alice: alice, bob: bob} do
    conn =
      Plug.Test.conn(:get, "/integrations/linear/callback")
      |> Plug.Test.init_test_session(%{
        linear_oauth: %{state: "state", user_id: alice.id, at: System.system_time(:second)}
      })
      |> Phoenix.Controller.fetch_flash()
      |> Plug.Conn.assign(:current_user, bob)

    conn = MinionsWeb.LinearController.callback(conn, %{"state" => "state", "code" => "unused"})
    assert_linear_result(conn, "authorization_failed")
    assert Plug.Conn.get_session(conn, :linear_oauth) == nil
  end

  defp callback(user, params) do
    Plug.Test.conn(:get, "/integrations/linear/callback")
    |> Plug.Test.init_test_session(%{
      linear_oauth: %{state: "state", user_id: user.id, at: System.system_time(:second)}
    })
    |> Phoenix.Controller.fetch_flash()
    |> Plug.Conn.assign(:current_user, user)
    |> MinionsWeb.LinearController.callback(Map.put(params, "state", "state"))
  end

  # The callback returns to Linear settings with the outcome as a one-time notice.
  defp assert_linear_result(conn, result) do
    assert Plug.Conn.get_resp_header(conn, "location") == ["/settings/linear"]
    assert Phoenix.Flash.get(conn.assigns.flash, :linear) == result
  end

  test "OAuth callback exchanges the code and saves the user's tokens", %{alice: alice} do
    Linear.configure("client-id", "client-secret")

    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      form = URI.decode_query(body)
      assert conn.request_path == "/oauth/token"
      assert form["grant_type"] == "authorization_code"
      assert form["code"] == "the-code"
      assert form["client_secret"] == "client-secret"
      assert form["redirect_uri"] == Linear.callback_url()

      Req.Test.json(conn, %{
        "access_token" => "access",
        "refresh_token" => "refresh",
        "expires_in" => 3600
      })
    end)

    conn = callback(alice, %{"code" => "the-code"})
    assert_linear_result(conn, "connected")
    connection = Linear.connection(alice)
    assert connection.auth_type == "oauth"
    assert connection.access_token == "access"
    assert connection.refresh_token == "refresh"
  end

  test "OAuth callback reports a declined authorization without calling Linear", %{
    alice: alice
  } do
    Req.Test.stub(__MODULE__, fn _conn -> flunk("Linear should not be called") end)
    conn = callback(alice, %{"error" => "access_denied"})
    assert_linear_result(conn, "denied")
    assert Linear.connection(alice) == nil
  end

  test "a rejected token exchange is logged with Linear's reason and saves nothing", %{
    alice: alice
  } do
    Linear.configure("client-id", "client-secret")

    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{"error" => "invalid_grant", "error_description" => "redirect mismatch"})
    end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        conn = callback(alice, %{"code" => "the-code"})
        assert_linear_result(conn, "authorization_failed")
      end)

    assert log =~ "HTTP 400 invalid_grant: redirect mismatch"
    refute log =~ "client-secret"
    refute log =~ "the-code"
    assert Linear.connection(alice) == nil
  end

  test "only administrators can change the OAuth app settings", %{alice: alice} do
    admin = Ash.Seed.seed!(Minions.Accounts.User, %{email: "admin@example.test", admin: true})
    input = %{client_id: "id", client_secret: "secret"}

    assert {:error, _} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:configure_linear, input, actor: alice)
             |> Ash.run_action()

    assert {:ok, _} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:configure_linear, input, actor: admin)
             |> Ash.run_action()

    assert Linear.credential().client_id == "id"
  end
end
