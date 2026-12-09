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
    _ in Minions.Workflow.Error -> linear_result(conn, "configure_first")
  end

  def callback(conn, params) do
    saved = get_session(conn, :linear_oauth)
    conn = delete_session(conn, :linear_oauth)

    cond do
      not valid_state?(saved, conn.assigns.current_user, params) ->
        linear_result(conn, "authorization_failed")

      # Linear sends the user back with `error` (access_denied) when they decline.
      is_binary(params["error"]) ->
        linear_result(conn, "denied")

      is_binary(params["code"]) ->
        Linear.exchange(params["code"], conn.assigns.current_user)
        linear_result(conn, "connected")

      true ->
        linear_result(conn, "authorization_failed")
    end
  rescue
    _ in Minions.Workflow.Error ->
      linear_result(conn, "authorization_failed")

    exception ->
      Logger.error("Linear OAuth callback failed: " <> Exception.format_banner(:error, exception))
      linear_result(conn, "authorization_failed")
  end

  # The Linear settings show the outcome once, as a notice.
  defp linear_result(conn, result) do
    conn |> put_flash(:linear, result) |> redirect(to: "/settings/linear")
  end

  defp valid_state?(saved, user, params) do
    saved && saved.user_id == user.id && is_binary(params["state"]) &&
      System.system_time(:second) - saved.at < 600 &&
      Plug.Crypto.secure_compare(saved.state, params["state"])
  end
end
