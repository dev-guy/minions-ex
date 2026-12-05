defmodule MinionsWeb.LinearController do
  use MinionsWeb, :controller
  alias Minions.Integrations.Linear

  def connect(conn, _params) do
    user = conn.assigns.current_user
    state = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
    url = Linear.authorize_url(state)

    conn
    |> put_session(:linear_oauth, %{
      state: state,
      at: System.system_time(:second),
      user_id: user.id
    })
    |> redirect(external: url)
  rescue
    _ in Minions.Workflow.Error -> redirect(conn, to: "/?linear=configure_first")
  end

  def callback(conn, params) do
    saved = get_session(conn, :linear_oauth)
    conn = delete_session(conn, :linear_oauth)

    if saved && saved.user_id == conn.assigns.current_user.id && is_binary(params["state"]) &&
         is_binary(params["code"]) &&
         System.system_time(:second) - saved.at < 600 &&
         Plug.Crypto.secure_compare(saved.state, params["state"]) do
      Linear.exchange(params["code"], conn.assigns.current_user)
      redirect(conn, to: "/?linear=connected")
    else
      redirect(conn, to: "/?linear=authorization_failed")
    end
  rescue
    _ in Minions.Workflow.Error ->
      conn |> delete_session(:linear_oauth) |> redirect(to: "/?linear=authorization_failed")
  end
end
