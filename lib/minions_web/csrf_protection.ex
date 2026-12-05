defmodule MinionsWeb.CSRFProtection do
  @moduledoc """
  `protect_from_forgery`, except that a stale token on a sign-in or sign-out form sends
  the browser back to a fresh sign-in page instead of raising.

  Tabs that load the sign-in page at the same time with an empty session (after an idle
  sign-out, for example) each mint their own CSRF token, and only the last one stays in
  the session cookie, so the other tabs' forms cannot submit.
  """
  import Plug.Conn

  alias Plug.CSRFProtection.InvalidCSRFTokenError

  def init(opts), do: Plug.CSRFProtection.init(opts)

  def call(conn, opts) do
    Plug.CSRFProtection.call(conn, opts)
  rescue
    e in InvalidCSRFTokenError ->
      if auth_path?(conn.path_info),
        do: restart_sign_in(conn),
        else: reraise(e, __STACKTRACE__)
  end

  defp auth_path?(["auth" | _]), do: true
  defp auth_path?(["sign-out"]), do: true
  defp auth_path?(_), do: false

  defp restart_sign_in(conn) do
    conn
    |> Phoenix.Controller.put_flash(
      :error,
      "Your session changed in another tab. Please sign in again."
    )
    |> Phoenix.Controller.redirect(to: "/sign-in")
    |> halt()
  end
end
