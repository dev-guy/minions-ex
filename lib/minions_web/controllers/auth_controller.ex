defmodule MinionsWeb.AuthController do
  use MinionsWeb, :controller
  use AshAuthentication.Phoenix.Controller

  def success(conn, activity, user, _token) do
    return_to = get_session(conn, :return_to) || ~p"/"

    message =
      case activity do
        {:confirm_new_user, :confirm} -> "Your email address has now been confirmed"
        {:password, :reset} -> "Your password has successfully been reset"
        _ -> "You are now signed in"
      end

    conn
    |> delete_session(:return_to)
    |> store_in_session(user)
    |> MinionsWeb.IdleTimeout.touch()
    # If your resource has a different name, update the assign name here (i.e :current_admin)
    |> assign(:current_user, user)
    |> put_flash(:info, message)
    |> redirect(to: return_to)
  end

  def failure(conn, _activity, _reason) do
    conn
    |> put_flash(:error, "Incorrect username or password")
    |> redirect(to: ~p"/sign-in")
  end

  # The browser reports user input here; it keeps the idle timeout from expiring.
  def activity(conn, _params),
    do: conn |> MinionsWeb.IdleTimeout.touch() |> send_resp(204, "")

  def sign_out(conn, params) do
    if user = conn.assigns[:current_user] do
      MinionsWeb.Endpoint.broadcast("agents:user:#{user.id}", "disconnect", %{})

      MinionsWeb.Endpoint.broadcast(
        MinionsWeb.DocumentSocket.user_topic(user.id),
        "disconnect",
        %{}
      )
    end

    conn
    |> clear_session(:minions)
    |> put_flash(:info, sign_out_message(params, conn.assigns[:current_user]))
    |> redirect(to: ~p"/sign-in")
  end

  defp sign_out_message(%{"reason" => "idle"}, user),
    do: "You were signed out after #{idle_minutes(user)} of inactivity"

  defp sign_out_message(_, _), do: "You are now signed out"

  defp idle_minutes(nil), do: "a period"

  defp idle_minutes(user) do
    case Minions.Workflow.SessionSettings.idle_minutes(user) do
      1 -> "1 minute"
      n -> "#{n} minutes"
    end
  end
end
