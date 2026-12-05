defmodule MinionsWeb.RequireAdmin do
  import Plug.Conn

  def init(opts), do: opts

  def call(%{assigns: %{current_user: %{admin: true}}} = conn, _opts), do: conn

  def call(conn, _opts) do
    conn |> send_resp(403, "Administrator access required") |> halt()
  end
end
