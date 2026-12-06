defmodule MinionsWeb.LinearController do
  use MinionsWeb, :controller
  require Logger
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

    cond do
      not valid_state?(saved, conn.assigns.current_user, params) ->
        redirect(conn, to: "/?linear=authorization_failed")

      # Linear sends the user back with `error` (access_denied) when they decline.
      is_binary(params["error"]) ->
        redirect(conn, to: "/?linear=denied")

      is_binary(params["code"]) ->
        Linear.exchange(params["code"], conn.assigns.current_user)
        redirect(conn, to: "/?linear=connected")

      true ->
        redirect(conn, to: "/?linear=authorization_failed")
    end
  rescue
    _ in Minions.Workflow.Error ->
      redirect(conn, to: "/?linear=authorization_failed")

    exception ->
      Logger.error("Linear OAuth callback failed: " <> Exception.format_banner(:error, exception))
      redirect(conn, to: "/?linear=authorization_failed")
  end

  defp valid_state?(saved, user, params) do
    saved && saved.user_id == user.id && is_binary(params["state"]) &&
      System.system_time(:second) - saved.at < 600 &&
      Plug.Crypto.secure_compare(saved.state, params["state"])
  end
end
