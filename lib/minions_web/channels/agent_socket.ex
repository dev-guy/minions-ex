defmodule MinionsWeb.AgentSocket do
  use Phoenix.Socket
  channel "agent:*", MinionsWeb.AgentChannel

  @impl true
  def connect(%{"token" => token}, socket, %{peer_data: %{address: address}})
      when address in [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}] do
    case Phoenix.Token.verify(MinionsWeb.Endpoint, "agent-terminal", token, max_age: 60) do
      {:ok, %{session_id: id, owner_id: owner_id} = claims} ->
        socket =
          assign(socket,
            session_id: id,
            owner_id: owner_id,
            kind: Map.get(claims, :kind, "agent")
          )

        authorized!(socket)
        {:ok, socket}

      _ ->
        :error
    end
  rescue
    _ -> :error
  end

  def connect(_, _, _), do: :error

  def authorized!(socket) do
    handler =
      case socket.assigns.kind do
        "agent" -> Minions.Agents.Actions
        "shell" -> Minions.Agents.Shells
      end

    session = handler.owned!(socket.assigns.session_id, socket.assigns.owner_id)
    :ok = handler.active!(session)
    session
  end

  @impl true
  def id(socket), do: "agents:user:#{socket.assigns.owner_id}"
end
