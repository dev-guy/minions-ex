defmodule MinionsWeb.AgentChannel do
  use MinionsWeb, :channel
  alias Minions.Agents.Terminal

  # Terminal input arrives per keystroke and mouse event; recheck the session no more often than this.
  @reauthorize_ms 5_000

  @impl true
  def join("agent:" <> id, _, socket) do
    if id == socket.assigns.session_id do
      session = MinionsWeb.AgentSocket.authorized!(socket)
      {:ok, terminal} = Terminal.ensure(session)
      snapshot = Terminal.subscribe(terminal)

      {:ok, snapshot,
       assign(socket, terminal: terminal, authorized_at: System.monotonic_time(:millisecond))}
    else
      {:error, %{message: "Session token mismatch."}}
    end
  rescue
    _ -> {:error, %{message: "The terminal is unavailable or no longer authorized."}}
  end

  @impl true
  def handle_in("history", params, socket) do
    socket = authorize(socket)

    case Terminal.history(socket.assigns.terminal, params["ansi"] == true) do
      {:ok, output} -> {:reply, {:ok, %{output: output}}, socket}
      {:error, message} -> {:reply, {:error, %{message: message}}, socket}
    end
  rescue
    _ -> {:stop, :normal, socket}
  end

  def handle_in("scroll_state", _, socket) do
    socket = authorize(socket)

    case Terminal.pane_state(socket.assigns.terminal) do
      {:ok, pane} ->
        {:reply, {:ok, %{scrolled: pane.scrolled_back, alternate: pane.alternate}}, socket}

      {:error, message} ->
        {:reply, {:error, %{message: message}}, socket}
    end
  rescue
    _ -> {:stop, :normal, socket}
  end

  def handle_in("control", %{"takeover" => true}, socket),
    do: operate(socket, fn -> Terminal.take_control(socket.assigns.terminal) end)

  def handle_in("control", _, socket),
    do: operate(socket, fn -> Terminal.control(socket.assigns.terminal) end)

  def handle_in("clear_history", _, socket),
    do: operate(socket, fn -> Terminal.clear_history(socket.assigns.terminal) end)

  def handle_in("clear_selection", params, socket),
    do:
      operate(socket, fn ->
        Terminal.clear_selection(socket.assigns.terminal, params["return_to_live"] == true)
      end)

  def handle_in("release_control", _, socket),
    do: operate(socket, fn -> Terminal.release_control(socket.assigns.terminal) end)

  def handle_in("input", %{"data" => data}, socket),
    do: operate(socket, fn -> Terminal.input(socket.assigns.terminal, data) end)

  def handle_in("resize", %{"cols" => cols, "rows" => rows}, socket),
    do: operate(socket, fn -> Terminal.resize(socket.assigns.terminal, cols, rows) end)

  def handle_in(_, _, socket),
    do: {:reply, {:error, %{message: "Unknown terminal event."}}, socket}

  defp operate(socket, fun) do
    socket = authorize(socket)

    case fun.() do
      :ok -> {:reply, :ok, socket}
      {:error, message} -> {:reply, {:error, %{message: message}}, socket}
    end
  rescue
    _ -> {:stop, :normal, socket}
  end

  @impl true
  def handle_info({:terminal_output, output}, socket) do
    push(socket, "output", %{data: output})
    {:noreply, socket}
  end

  def handle_info({:terminal_control, pid}, socket) do
    push(socket, "control", %{mine: pid == self(), controlled: not is_nil(pid)})
    {:noreply, socket}
  end

  def handle_info({:terminal_automation, active, input_allowed}, socket) do
    push(socket, "automation", %{active: active, inputAllowed: input_allowed})
    {:noreply, socket}
  end

  def handle_info({:terminal_automation, active}, socket) do
    push(socket, "automation", %{active: active})
    {:noreply, socket}
  end

  def handle_info(:terminal_history_cleared, socket) do
    push(socket, "history_cleared", %{})
    {:noreply, socket}
  end

  def handle_info(:terminal_ended, socket) do
    push(socket, "ended", %{})
    {:noreply, socket}
  end

  def handle_info(:terminal_closed, socket) do
    push(socket, "ended", %{closed: true})
    {:noreply, socket}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp authorize(socket) do
    now = System.monotonic_time(:millisecond)

    if now - socket.assigns.authorized_at < @reauthorize_ms do
      socket
    else
      MinionsWeb.AgentSocket.authorized!(socket)
      assign(socket, :authorized_at, now)
    end
  end
end
