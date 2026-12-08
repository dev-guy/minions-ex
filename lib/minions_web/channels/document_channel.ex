defmodule MinionsWeb.DocumentChannel do
  @moduledoc """
  Pushes `saved`, `created` and `deleted` for every document. Each names the document;
  a view fetches what changed through RPC, so it sees what its own reads may.
  """
  use MinionsWeb, :channel

  @impl true
  def join("documents", _payload, socket) do
    :ok = Phoenix.PubSub.subscribe(Minions.PubSub, Minions.Workflow.Document.topic())
    {:ok, socket}
  end

  @impl true
  def handle_info({:documents, event, payload}, socket) do
    push(socket, event, payload)
    {:noreply, socket}
  end
end
