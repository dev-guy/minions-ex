defmodule MinionsWeb.IdleTimeout do
  @moduledoc """
  Signs a user out after their idle timeout without activity: their own choice or the
  installation default, capped at its maximum (`Minions.Workflow.SessionSettings`).

  Dashboards poll on their own, so ordinary requests do not count as activity. Signing
  in, loading a page and the browser's activity ping (`touch/1`) do.
  """
  import Plug.Conn

  @key "last_active_at"
  # The browser pings at most once a minute, so the last activity it reports can lag
  # the real one by that much. The browser signs out on time; this allowance keeps the
  # server from expiring the session first.
  @ping_allowance_ms 2 * 60 * 1000

  def idle_limit_ms(user), do: Minions.Workflow.SessionSettings.idle_minutes(user) * 60 * 1000

  def init(opts), do: opts

  def call(conn, _opts) do
    case {conn.assigns[:current_user], get_session(conn, @key)} do
      {nil, _} ->
        conn

      {user, last} when is_integer(last) ->
        if now() - last > idle_limit_ms(user) + @ping_allowance_ms,
          do: expire(conn, user),
          else: touch_page_load(conn)

      # Sessions from before idle tracking start their clock now.
      _ ->
        touch(conn)
    end
  end

  def touch(conn), do: put_session(conn, @key, now())

  defp touch_page_load(%{method: "GET"} = conn), do: touch(conn)
  defp touch_page_load(conn), do: conn

  defp expire(conn, user) do
    MinionsWeb.Endpoint.broadcast("agents:user:#{user.id}", "disconnect", %{})

    MinionsWeb.Endpoint.broadcast(
      MinionsWeb.DocumentSocket.user_topic(user.id),
      "disconnect",
      %{}
    )

    conn
    |> AshAuthentication.Phoenix.Controller.clear_session(:minions)
    |> assign(:current_user, nil)
    |> Phoenix.Controller.put_flash(
      :info,
      "You were signed out after #{minutes(Minions.Workflow.SessionSettings.idle_minutes(user))} of inactivity"
    )
  end

  defp minutes(1), do: "1 minute"
  defp minutes(n), do: "#{n} minutes"

  defp now, do: System.system_time(:millisecond)
end
