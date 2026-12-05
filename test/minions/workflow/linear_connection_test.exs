defmodule Minions.LinearConnectionTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.Linear
  alias Minions.Workflow.LinearConnection
  require Ash.Query

  setup do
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
      |> Plug.Conn.assign(:current_user, bob)

    conn = MinionsWeb.LinearController.callback(conn, %{"state" => "state", "code" => "unused"})
    assert Plug.Conn.get_resp_header(conn, "location") == ["/?linear=authorization_failed"]
    assert Plug.Conn.get_session(conn, :linear_oauth) == nil
  end
end
