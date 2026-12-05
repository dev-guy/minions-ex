defmodule MinionsWeb.UserController do
  use MinionsWeb, :controller

  alias Minions.Accounts.User
  plug MinionsWeb.RequireAdmin

  def index(conn, _params), do: render_users(conn)

  def create(conn, %{"user" => params}) do
    params =
      Map.take(params, ["username", "email", "first_name", "last_name", "admin", "password"])

    User
    |> Ash.Changeset.for_create(:create_user, params, actor: conn.assigns.current_user)
    |> Ash.create()
    |> case do
      {:ok, _user} ->
        conn |> put_flash(:info, "User created") |> redirect(to: ~p"/users")

      {:error, _error} ->
        conn
        |> put_flash(
          :error,
          "Could not create user. Use a unique username and a password of 12–72 bytes."
        )
        |> put_status(:unprocessable_entity)
        |> render_users(Map.delete(params, "password"))
    end
  end

  def set_password(conn, %{"id" => id, "user" => %{"password" => password}}) do
    with {:ok, user} when not is_nil(user) <- Ash.get(User, id, actor: conn.assigns.current_user),
         {:ok, _user} <-
           user
           |> Ash.Changeset.for_update(:set_password, %{password: password},
             actor: conn.assigns.current_user
           )
           |> Ash.update() do
      conn
      |> put_flash(:info, "Password updated. Existing sessions have been revoked.")
      |> redirect(to: ~p"/users")
    else
      _ ->
        conn
        |> put_flash(:error, "Could not set password. Use 12–72 bytes.")
        |> put_status(:unprocessable_entity)
        |> render_users()
    end
  end

  defp render_users(conn, params \\ %{}) do
    users =
      User |> Ash.Query.for_read(:read, %{}, actor: conn.assigns.current_user) |> Ash.read!()

    render(conn, :index, users: users, form: Phoenix.Component.to_form(params, as: :user))
  end
end
