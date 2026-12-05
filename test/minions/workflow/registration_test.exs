defmodule Minions.RegistrationTest do
  use Minions.DataCase, async: false
  import Phoenix.ConnTest
  @endpoint MinionsWeb.Endpoint
  alias Minions.Accounts.User
  @password "a secure test password"

  setup do
    admin = Ash.Seed.seed!(User, %{username: "test-admin", admin: true})
    %{admin: admin, strategy: AshAuthentication.Info.strategy!(User, :password)}
  end

  test "admins create accounts; username/password sign-in and sign-out work", %{
    admin: admin,
    strategy: strategy
  } do
    assert {:ok, created} = create_user(admin, "alice")
    assert created.hashed_password != @password

    assert {:ok, user} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               username: "ALICE",
               password: @password
             })

    assert user.id == created.id

    assert {:error, _} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               username: "alice",
               password: "incorrect"
             })

    assert {:error, _} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               username: "missing",
               password: @password
             })

    conn = session_conn(user)
    response = post(conn, "/rpc/run", %{action: "user_session"})
    assert %{"success" => true, "data" => %{"username" => "alice"}} = json_response(response, 200)
    signed_out = delete(recycle(response), "/sign-out")
    assert redirected_to(signed_out) == "/sign-in"
    assert post(recycle(response), "/rpc/run", %{action: "user_session"}).status == 401
  end

  test "password form signs in through HTTP without registration or email links", %{admin: admin} do
    assert {:ok, _} = create_user(admin, "web-user")
    page = get(build_conn(), "/sign-in") |> html_response(200) |> LazyHTML.from_document()
    assert Enum.count(LazyHTML.query(page, "input[name='user[username]']")) == 1
    assert Enum.count(LazyHTML.query(page, "input[type='password']")) == 1
    assert Enum.empty?(LazyHTML.query(page, "input[type='email']"))

    response =
      post(build_conn(), "/auth/user/password/sign_in", %{
        user: %{username: "web-user", password: @password}
      })

    assert redirected_to(response) == "/"
    assert get(recycle(response), "/users").status == 403
  end

  test "ordinary users and anonymous callers cannot create users or set passwords", %{
    admin: admin
  } do
    {:ok, user} = create_user(admin, "member")

    for actor <- [nil, user] do
      assert {:error, _} = create_user(actor, "forbidden")

      assert {:error, _} =
               user
               |> Ash.Changeset.for_update(:set_password, %{password: @password}, actor: actor)
               |> Ash.update()
    end

    assert get(session_conn(user), "/users").status == 403

    assert post(session_conn(user), "/users", %{
             user: %{username: "intruder", password: @password, admin: true}
           }).status == 403

    assert post(session_conn(user), "/users/#{admin.id}/password", %{user: %{password: @password}}).status ==
             403

    assert redirected_to(get(build_conn(), "/users")) == "/sign-in"
    assert :error = AshAuthentication.Info.strategy(User, :magic_link)

    refute Enum.any?(
             AshAuthentication.Strategy.routes(AshAuthentication.Info.strategy!(User, :password)),
             fn route -> inspect(route) =~ "register" end
           )
  end

  test "password changes revoke sessions and reject old passwords", %{
    admin: admin,
    strategy: strategy
  } do
    {:ok, _} = create_user(admin, "reset-me")

    {:ok, user} =
      AshAuthentication.Strategy.action(strategy, :sign_in, %{
        username: "reset-me",
        password: @password
      })

    conn = session_conn(user)
    new_password = "the new test password"

    assert {:ok, _} =
             user
             |> Ash.Changeset.for_update(:set_password, %{password: new_password}, actor: admin)
             |> Ash.update()

    assert post(conn, "/rpc/run", %{action: "user_session"}).status == 401

    assert {:error, _} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               username: "reset-me",
               password: @password
             })

    assert {:ok, _} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               username: "reset-me",
               password: new_password
             })
  end

  test "admin page renders forms and never echoes submitted passwords", %{admin: admin} do
    conn = session_conn(admin)
    body = conn |> get("/users") |> html_response(200)
    html = LazyHTML.from_document(body)
    assert LazyHTML.query(html, "#create-user-form") |> Enum.count() == 1
    response = post(conn, "/users", %{user: %{username: "invalid", password: "too-short"}})
    refute html_response(response, 422) =~ "too-short"
  end

  test "seeding creates admin only once and never returns the original password again", %{
    strategy: strategy
  } do
    assert {:ok, {:created, password}} = Minions.Accounts.AdminSeed.run()
    assert byte_size(password) >= 32

    assert {:ok, %{admin: true} = admin} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               username: "admin",
               password: password
             })

    hash = admin.hashed_password
    assert {:ok, :already_seeded} = Minions.Accounts.AdminSeed.run()
    assert Ash.get!(User, admin.id, authorize?: false).hashed_password == hash
  end

  test "password limits, missing usernames and duplicate usernames are rejected", %{admin: admin} do
    for password <- ["short", String.duplicate("x", 73), String.duplicate("é", 40)] do
      assert {:error, _} = create_user(admin, "bad", password)
    end

    assert {:error, _} = create_user(admin, nil)
    assert {:ok, _} = create_user(admin, "unique")
    assert {:error, _} = create_user(admin, "UNIQUE")
  end

  defp create_user(actor, username, password \\ @password) do
    User
    |> Ash.Changeset.for_create(:create_user, %{username: username, password: password},
      actor: actor
    )
    |> Ash.create()
  end

  defp session_conn(user) do
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
    user = Ash.Resource.put_metadata(user, :token, token)

    build_conn()
    |> Plug.Test.init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end
end
