defmodule Minions.Agents.Terminal do
  @moduledoc "One PTY per session, bounded replay, and one browser writer at a time."
  use GenServer
  alias Minions.Agents.{Runtime, ShellSession, TerminalUsage}
  alias Minions.Workflow.TmuxSettings
  @buffer_limit 1_000_000
  @ansi ~r/\e\[[0-?]*[ -\/]*[@-~]/
  @mouse_report ~r/\e\[<(\d+);(\d+);(\d+)([Mm])/

  def retry(pid, run), do: GenServer.call(pid, {:retry, run})
  def start_action(pid, run), do: GenServer.call(pid, {:start_action, run})

  def resetting?(id) do
    case Registry.lookup(Minions.AgentRegistry, id) do
      [{pid, _}] -> GenServer.call(pid, :resetting?)
      [] -> false
    end
  end

  def start_link(session, tmux_settings \\ TmuxSettings.defaults()),
    do: GenServer.start_link(__MODULE__, {session, tmux_settings}, name: via(session.id))

  defp via(id), do: {:via, Registry, {Minions.AgentRegistry, id}}

  # Settings are read here, in the caller, which may own the database connection.
  def ensure(session) do
    spec = child_spec(session, TmuxSettings.current())

    case DynamicSupervisor.start_child(Minions.AgentSupervisor, spec) do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      error -> error
    end
  end

  def subscribe(pid), do: GenServer.call(pid, {:subscribe, self()})
  def control(pid), do: GenServer.call(pid, {:control, self()})
  def take_control(pid), do: GenServer.call(pid, {:take_control, self()})
  def release_control(pid), do: GenServer.call(pid, {:release_control, self()})
  def input(pid, data), do: GenServer.call(pid, {:input, self(), data})
  def resize(pid, cols, rows), do: GenServer.call(pid, {:resize, self(), cols, rows})
  def clear_history(pid), do: GenServer.call(pid, {:clear_history, self()})
  def history(pid, ansi? \\ false), do: GenServer.call(pid, {:history, self(), ansi?})

  def pane_state(pid), do: GenServer.call(pid, {:pane_state, self()})

  def clear_selection(pid, return_to_live? \\ false),
    do: GenServer.call(pid, {:clear_selection, self(), return_to_live?})

  @impl true
  def init({session, tmux_settings}) do
    Process.flag(:trap_exit, true)
    rows = 24

    # Linked: if this process exits, erlexec stops the tmux client; tmux keeps running.
    {:ok, client, os_pid} =
      :exec.run_link(Runtime.attach_argv(session.tmux_name, tmux_settings), [
        :stdin,
        {:stdout, self()},
        {:stderr, :stdout},
        :pty,
        {:winsz, {rows, 80}},
        {:env, [{"TERM", "xterm-256color"}]}
      ])

    Phoenix.PubSub.subscribe(Minions.PubSub, "agent:#{session.id}")

    {:ok,
     %{
       client: client,
       os_pid: os_pid,
       rows: rows,
       application_escape: tmux_settings.application_escape,
       dragging: false,
       session: session,
       viewers: %{},
       writer: nil,
       buffer: "",
       # Agent sessions wait in Runtime's start gate until the first controlled resize.
       start_gated: not match?(%ShellSession{}, session),
       ended: false,
       exit_check: false,
       redraw_timer: nil,
       usage_timer: nil,
       pending_usage_at: nil
     }}
  end

  @impl true
  def handle_call(:resetting?, _from, state),
    do: {:reply, not is_nil(Map.get(state, :automation)), state}

  def handle_call({:clear_history, pid}, _from, %{writer: pid, ended: false} = state) do
    case Runtime.clear_history(state.session.tmux_name) do
      :ok ->
        # Clear xterm scrollback on live viewers and when replaying on reconnect.
        cleared = "\e[3J"
        broadcast(state, {:terminal_output, Base.encode64(cleared)})
        broadcast(state, :terminal_history_cleared)
        {:reply, :ok, %{state | buffer: state.buffer <> cleared}}

      {:error, _} = error ->
        {:reply, error, state}
    end
  end

  def handle_call({:clear_history, _}, _from, state),
    do: {:reply, {:error, "Take control before clearing terminal scrollback."}, state}

  def handle_call({:history, pid, ansi?}, _from, state) when is_boolean(ansi?) do
    result =
      if Map.has_key?(state.viewers, pid),
        do: Runtime.history(state.session.tmux_name, ansi?),
        else: {:error, "Attach first."}

    {:reply, result, state}
  end

  def handle_call({:pane_state, pid}, _from, state) do
    result =
      cond do
        not Map.has_key?(state.viewers, pid) -> {:error, "Attach first."}
        state.ended -> {:ok, %{scrolled_back: false, alternate: false}}
        true -> {:ok, Runtime.pane_state(state.session.tmux_name)}
      end

    {:reply, result, state}
  end

  def handle_call(
        {:clear_selection, pid, return_to_live?},
        _from,
        %{writer: pid, ended: false} = state
      ),
      do: {:reply, Runtime.clear_selection(state.session.tmux_name, return_to_live?), state}

  def handle_call({:clear_selection, _, _}, _from, state),
    do: {:reply, {:error, "Take control before changing terminal selection."}, state}

  def handle_call({operation, run}, _from, state) when operation in [:start_action, :retry] do
    if state.ended || Map.get(state, :automation) do
      {:reply, {:error, "The terminal is unavailable or already preparing an action."}, state}
    else
      automation = %{
        run: run,
        reuse_process?: operation == :retry,
        ref: make_ref(),
        step: :ready,
        submitted: false,
        output: "",
        input_allowed: operation == :start_action
      }

      state = Map.put(state, :automation, automation)

      if operation == :retry do
        write_input(state, <<21>>)
        {:reply, :ok, begin_step(state, :clear, "/clear")}
      else
        broadcast(state, {:terminal_automation, true, true})
        Process.send_after(self(), {:reset_timeout, automation.ref, :ready}, 30_000)
        {:reply, :ok, advance_reset(state, state.buffer)}
      end
    end
  end

  # Preparation may pause at an explicit shell approval. Only approval/navigation
  # keys are accepted then; normal typing stays locked until the skill starts.
  def handle_call(
        {:input, pid, data},
        _from,
        %{writer: pid, ended: false, automation: %{input_allowed: true}} = state
      )
      when data in [
             "\r",
             "\n",
             "\e",
             "\e[A",
             "\e[B",
             "\e[C",
             "\e[D",
             "y",
             "Y",
             "n",
             "N",
             "p",
             "P",
             "1",
             "2",
             "3",
             <<3>>
           ] do
    write_input(state, data)
    {:reply, :ok, record_usage(state)}
  end

  def handle_call({:input, _, _}, _from, %{automation: automation} = state)
      when not is_nil(automation),
      do: {:reply, {:error, "The app is preparing the action. Wait for it to finish."}, state}

  def handle_call({:subscribe, pid}, _from, state) do
    viewers = Map.put_new_lazy(state.viewers, pid, fn -> Process.monitor(pid) end)

    {:reply,
     %{
       output: Base.encode64(state.buffer),
       controlled: not is_nil(state.writer),
       ended: state.ended,
       automating: not is_nil(Map.get(state, :automation)),
       inputAllowed: get_in(state, [:automation, :input_allowed]) == true,
       applicationEscape: state.application_escape
     }, record_usage(%{state | viewers: viewers})}
  end

  def handle_call({:control, pid}, _from, %{writer: writer, ended: false} = state)
      when writer in [nil, pid] do
    if Map.has_key?(state.viewers, pid) do
      broadcast(state, {:terminal_control, pid})
      {:reply, :ok, schedule_redraw(%{state | writer: pid})}
    else
      {:reply, {:error, "Attach first."}, state}
    end
  end

  def handle_call({:control, _}, _from, state),
    do:
      {:reply, {:error, "Another viewer controls the terminal, or the terminal has ended."},
       state}

  def handle_call({:release_control, pid}, _from, %{writer: pid} = state) do
    broadcast(state, {:terminal_control, nil})
    {:reply, :ok, %{state | writer: nil}}
  end

  def handle_call({:take_control, pid}, _from, %{ended: false} = state) do
    if Map.has_key?(state.viewers, pid) do
      broadcast(state, {:terminal_control, pid})
      {:reply, :ok, schedule_redraw(%{state | writer: pid})}
    else
      {:reply, {:error, "Attach first."}, state}
    end
  end

  def handle_call({:take_control, _}, _from, state),
    do: {:reply, {:error, "The terminal has ended."}, state}

  def handle_call({:release_control, _pid}, _from, %{writer: nil} = state),
    do: {:reply, :ok, state}

  def handle_call({:release_control, _pid}, _from, state),
    do: {:reply, {:error, "Only the current controller can release control."}, state}

  def handle_call({:input, pid, data}, _from, %{writer: pid, ended: false} = state)
      when is_binary(data) and byte_size(data) <= 16_384 do
    {:reply, :ok, state |> forward_input(data) |> record_usage()}
  end

  def handle_call({:input, pid, data}, _from, %{writer: pid, ended: false} = state)
      when is_binary(data),
      do: {:reply, {:error, "The input is too large to send at once."}, state}

  def handle_call({:input, _, _}, _from, state),
    do: {:reply, {:error, "Take control before typing."}, state}

  def handle_call({:resize, pid, cols, rows}, _from, %{writer: pid, ended: false} = state)
      when is_integer(cols) and is_integer(rows) and cols in 2..500 and rows in 2..500 do
    :exec.winsz(state.os_pid, rows, cols)
    if state.start_gated, do: send(self(), {:release_start, cols, rows, 25})
    {:reply, :ok, schedule_redraw(%{state | rows: rows, start_gated: false})}
  end

  def handle_call({:resize, _, _, _}, _from, state), do: {:reply, :ok, state}

  @impl true
  def handle_info(:flush_terminal_usage, state) do
    flush_usage(state)
    {:noreply, %{state | usage_timer: nil, pending_usage_at: nil}}
  end

  def handle_info(:redraw, state) do
    unless state.ended, do: Runtime.redraw_clients(state.session.tmux_name)
    {:noreply, %{state | redraw_timer: nil}}
  end

  # The tmux client applies a resize asynchronously; release once the window has it.
  def handle_info({:release_start, cols, rows, attempts}, state) do
    if attempts == 0 or Runtime.window_size(state.session.tmux_name) == {cols, rows},
      do: Runtime.release_start(state.session.tmux_name),
      else: Process.send_after(self(), {:release_start, cols, rows, attempts - 1}, 20)

    {:noreply, state}
  end

  def handle_info({:stdout, os_pid, bytes}, %{os_pid: os_pid} = state) do
    buffer = state.buffer <> bytes

    buffer =
      if byte_size(buffer) > @buffer_limit,
        do: binary_part(buffer, byte_size(buffer) - @buffer_limit, @buffer_limit),
        else: buffer

    broadcast(state, {:terminal_output, Base.encode64(bytes)})
    state = watch_exit(%{state | buffer: buffer}, bytes)
    {:noreply, advance_reset(state, bytes)}
  end

  # An agent that exits cleanly (as when quit with Ctrl-C) closes its session. A
  # failed agent keeps its dead pane so its error stays readable.
  def handle_info(:check_exit, state) do
    state = Map.put(state, :exit_check, false)

    if is_nil(Map.get(state, :automation)) and Runtime.exit_code(state.session.tmux_name) == 0,
      do: Minions.Agents.Actions.close_exited!(state.session.id)

    {:noreply, state}
  end

  def handle_info({:EXIT, client, _}, %{client: client} = state) do
    case state.session do
      %ShellSession{} = session ->
        if Runtime.alive?(session.tmux_name) do
          broadcast(state, :terminal_ended)
        else
          Ash.update!(session, %{closed_at: session.closed_at || Minions.Workflow.Store.now()})
          broadcast(state, :terminal_closed)
        end

      session ->
        if Runtime.alive?(session.tmux_name) do
          broadcast(state, :terminal_ended)
        else
          Minions.Agents.Actions.mark_gone!(session.id)
          broadcast(state, :terminal_closed)
        end
    end

    state =
      if Map.get(state, :automation),
        do: finish_reset(state, {:error, "Terminal ended before the retry was prepared."}),
        else: state

    {:noreply, %{state | ended: true, writer: nil}}
  end

  def handle_info({:EXIT, pid, :normal}, state) when is_pid(pid), do: {:noreply, state}

  def handle_info({:DOWN, _ref, :process, pid, _}, state) do
    writer = if state.writer == pid, do: nil, else: state.writer
    if state.writer == pid, do: broadcast(state, {:terminal_control, nil})
    state = %{state | viewers: Map.delete(state.viewers, pid), writer: writer}

    if map_size(state.viewers) == 0 && is_nil(Map.get(state, :automation)),
      do: {:stop, :normal, state},
      else: {:noreply, state}
  end

  def handle_info(:session_closed, state) do
    broadcast(state, :terminal_ended)
    {:stop, :normal, state}
  end

  def handle_info({:type_line, ref, step, line}, %{automation: %{ref: ref, step: step}} = state) do
    # Bracketed paste delivers the full prompt without per-byte delays or
    # Codex's timing-based paste detection. Slash commands stay ordinary input.
    input = if step == :skill, do: "\e[200~" <> line <> "\e[201~", else: line
    write_input(state, input)
    Process.send_after(self(), {:submit_line, ref, step}, 100)
    {:noreply, state}
  end

  def handle_info({:submit_line, ref, step}, %{automation: %{ref: ref, step: step}} = state) do
    state = %{state | automation: %{state.automation | submitted: true, output: ""}}
    write_input(state, "\r")

    state =
      case step do
        :skill ->
          finish_reset(state, :ok)

        _ ->
          state
      end

    {:noreply, state}
  end

  def handle_info({:reset_timeout, ref, step}, %{automation: %{ref: ref, step: step}} = state) do
    {:noreply,
     finish_reset(
       state,
       {:error,
        "#{Minions.Agents.Harnesses.label(state.automation.run.agent)} did not confirm #{step}. The skill was not invoked. Inspect the terminal before retrying."}
     )}
  end

  def handle_info({event, _, _, _}, state) when event == :type_line, do: {:noreply, state}

  def handle_info({event, _, _}, state) when event in [:submit_line, :reset_timeout],
    do: {:noreply, state}

  defp begin_step(state, step, line) do
    automation = %{
      state.automation
      | step: step,
        submitted: false,
        output: "",
        input_allowed: false
    }

    broadcast(state, {:terminal_automation, true, false})
    send(self(), {:type_line, automation.ref, step, line})

    Process.send_after(
      self(),
      {:reset_timeout, automation.ref, step},
      Application.get_env(
        :minions,
        :agent_retry_timeout,
        30_000
      )
    )

    %{state | automation: automation}
  end

  defp advance_reset(%{automation: %{step: step} = automation} = state, bytes) do
    output = automation.output <> bytes

    output =
      if byte_size(output) > 64_000,
        do: binary_part(output, byte_size(output) - 64_000, 64_000),
        else: output

    plain = String.replace(output, @ansi, "")
    state = %{state | automation: %{automation | output: output}}

    cond do
      (step == :ready || (step == :clear && automation.submitted)) &&
          ready?(automation.run, plain) ->
        prepare_invocation(state)

      step == :model && automation.submitted &&
          String.contains?(
            plain,
            "Model changed to #{automation.run.model} #{automation.run.effort}"
          ) ->
        invoke(state)

      true ->
        state
    end
  end

  defp advance_reset(state, _), do: state

  # Only harnesses that have their prompt typed reach here; the adapter knows its screen.
  defp ready?(run, screen) do
    {:typed, ready?} = Minions.Agents.Harnesses.adapter!(run.agent).prompt_delivery()
    ready?.(screen)
  end

  defp prepare_invocation(%{automation: %{reuse_process?: true, run: run}} = state),
    do: begin_step(state, :model, "/model #{run.model} --reasoning=#{run.effort}")

  defp prepare_invocation(state), do: invoke(state)

  # With no Settings prompt and no extra instructions, a plain session has nothing to send.
  defp invoke(state) do
    case Runtime.invocation(state.automation.run) do
      "" -> finish_reset(state, :ok)
      line -> begin_step(state, :skill, line)
    end
  end

  defp finish_reset(state, result) do
    Minions.Agents.Actions.finish_retry(state.automation.run.id, result)
    broadcast(state, {:terminal_automation, false, false})
    Map.put(state, :automation, nil)
  end

  # tmux repaints only when the size changes. The browser's screen can drift from
  # tmux's with no net change, e.g. a row lost and regained, or a replay after a
  # reconnect, so the controller's resize or takeover always repaints. One repaint
  # covers a burst of resizes.
  defp schedule_redraw(%{redraw_timer: nil} = state),
    do: %{state | redraw_timer: Process.send_after(self(), :redraw, 50)}

  defp schedule_redraw(state), do: state

  defp write_input(state, data), do: :exec.send(state.os_pid, data)

  defp forward_input(state, data) do
    reports = Regex.scan(@mouse_report, data)

    if reports == [] or Enum.map_join(reports, &hd/1) != data do
      write_input(state, data)
      state
    else
      Enum.reduce(reports, state, &forward_mouse_report/2)
    end
  end

  defp forward_mouse_report([report, button, column, row, kind], state) do
    [button, column, row] = Enum.map([button, column, row], &String.to_integer/1)

    dragging =
      case kind do
        "M" when button == 32 ->
          true

        "m" when button == 0 ->
          # Releasing a drag on an edge row would leave tmux auto-scrolling. Freeze the
          # endpoints, then report an interior move to cancel tmux's edge timer. The
          # original release restores the exact cursor position without changing the
          # frozen selection or the history viewport.
          if state.dragging and row in [1, state.rows] and state.rows > 2 and
               Runtime.stop_selection(state.session.tmux_name) do
            inside = if row == 1, do: 2, else: state.rows - 1
            write_input(state, "\e[<32;#{column};#{inside}M")
          end

          false

        _ ->
          state.dragging
      end

    write_input(state, report)
    %{state | dragging: dragging}
  end

  # Persist the first event immediately, then coalesce keystrokes for one second.
  # Keep the final event's timestamp so an idle terminal never loses its last use.
  defp record_usage(%{usage_timer: nil} = state) do
    TerminalUsage.record(state.session, DateTime.utc_now())
    timer = Process.send_after(self(), :flush_terminal_usage, 1000)
    %{state | usage_timer: timer}
  end

  defp record_usage(state),
    do: %{state | pending_usage_at: DateTime.utc_now()}

  defp flush_usage(%{pending_usage_at: nil}), do: :ok
  defp flush_usage(state), do: TerminalUsage.record(state.session, state.pending_usage_at)

  # tmux draws an agent's remain-on-exit line, which ends "This does not establish
  # that the workflow completed", when the agent exits; only then is its exit status
  # worth reading. The tail of earlier output catches the word split across reads.
  @exit_marker "establish"
  defp watch_exit(%{session: %ShellSession{}} = state, _bytes), do: state
  defp watch_exit(%{exit_check: true} = state, _bytes), do: state

  defp watch_exit(state, bytes) do
    previous = byte_size(state.buffer) - byte_size(bytes)
    overlap = min(previous, byte_size(@exit_marker))
    recent = binary_part(state.buffer, previous - overlap, overlap + byte_size(bytes))

    if String.contains?(recent, @exit_marker) do
      Process.send_after(self(), :check_exit, 200)
      Map.put(state, :exit_check, true)
    else
      state
    end
  end

  defp broadcast(state, message), do: Enum.each(Map.keys(state.viewers), &send(&1, message))

  @impl true
  def terminate(_, state) do
    flush_usage(state)
    :ok
  end

  # tmux reads terminal features when the client attaches, so a client keeps its
  # settings until it reattaches.
  def child_spec(session, tmux_settings \\ TmuxSettings.defaults()),
    do: %{
      id: session.id,
      start: {__MODULE__, :start_link, [session, tmux_settings]},
      restart: :temporary
    }
end
