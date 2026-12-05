defmodule MinionsWeb.LocalOnly do
  import Plug.Conn

  @hosts if Mix.env() == :test,
           do: ["localhost", "127.0.0.1", "::1", "www.example.com"],
           else: ["localhost", "127.0.0.1", "::1"]
  def init(opts), do: opts

  def call(conn, _opts) do
    if conn.remote_ip in [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}] and conn.host in @hosts do
      conn
    else
      conn |> send_resp(403, "The application is available on localhost only.") |> halt()
    end
  end
end
