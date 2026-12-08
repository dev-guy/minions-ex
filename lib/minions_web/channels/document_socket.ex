defmodule MinionsWeb.DocumentSocket do
  @moduledoc "Carries document saves, starts and deletes to open document views."
  use Phoenix.Socket
  channel "documents", MinionsWeb.DocumentChannel

  @impl true
  def connect(%{"token" => token}, socket, %{peer_data: %{address: address}})
      when address in [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}] do
    case Phoenix.Token.verify(MinionsWeb.Endpoint, "document-socket", token, max_age: 60) do
      {:ok, user_id} -> {:ok, assign(socket, :user_id, user_id)}
      _ -> :error
    end
  end

  def connect(_, _, _), do: :error

  @impl true
  def id(socket), do: user_topic(socket.assigns.user_id)

  @doc "Signing out broadcasts `disconnect` here to close the user's sockets."
  def user_topic(user_id), do: "documents:user:#{user_id}"
end
