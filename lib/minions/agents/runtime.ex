defmodule Minions.Agents.Runtime do
  @moduledoc "Persistent tmux process lifecycle. No shell interpolation of action inputs."
  alias Minions.LocalGit.Command
  import Minions.Workflow.Store, only: [fail: 2]

  def socket,
    do:
      "minions-" <>
        String.slice(:crypto.hash(:sha256, File.cwd!()) |> Base.encode16(case: :lower), 0, 12)

  @exit_status ~S|exited#{?pane_dead_signal, (signal #{pane_dead_signal}), (status #{pane_dead_status})}. This does not establish that the workflow completed.|

  def executable!(name),
    do:
      System.find_executable(name) ||
        fail("missing_tool", "Install #{name} and restart the application.")

  def codex_executable, do: Application.get_env(:minions, :agent_codex_executable, "codex")
  def claude_executable, do: Application.get_env(:minions, :agent_claude_executable, "claude")

  def agent_executable("claude"), do: claude_executable()
  def agent_executable("codex"), do: codex_executable()

  def agent_name("claude"), do: "Claude"
  def agent_name("codex"), do: "Codex"

  # history-limit is set per session because tmux applies a changed global limit to
  # every pane; a saved limit therefore reaches sessions started after it.
  def start_shell(session, cwd, history_limit, env \\ []) do
    shell = System.get_env("SHELL") || "/bin/sh"
    executable!(shell)

    new_session(session.tmux_name, cwd, [shell, "-i"], [], history_limit, env, fn ->
      fail("terminal_start_failed", "tmux could not start the terminal.")
    end)
  end

  # hook_args are the agent's notification hook options, or [] when they are off.
  def start(session, run, cwd, history_limit, env \\ [], hook_args \\ []) do
    argv = start_gate(session.tmux_name) ++ agent_argv(run, cwd, hook_args)

    # The dead pane keeps the agent's exit status readable by exit_code/1.
    window_options =
      for {option, value} <- [
            {"remain-on-exit", "on"},
            {"remain-on-exit-format", agent_name(run.agent) <> " " <> @exit_status}
          ],
          arg <- ["set-window-option", "-t", session.tmux_name, option, value, ";"],
          do: arg

    new_session(session.tmux_name, cwd, argv, window_options, history_limit, env, fn ->
      fail("agent_start_failed", "tmux could not start the agent terminal.")
    end)
  end

  # Agents redraw in place, so a resize after their first frame leaves stale copies
  # in tmux history. The agent waits until Terminal has applied the browser's size,
  # or until the timeout if no browser takes control.
  @start_gate ~S"""
  tmux="$1"; socket="$2"; channel="$3"; seconds="$4"; shift 4
  (sleep "$seconds"; "$tmux" -L "$socket" wait-for -S "$channel") >/dev/null 2>&1 &
  "$tmux" -L "$socket" wait-for "$channel"
  exec "$@"
  """

  defp start_gate(name) do
    case Application.get_env(:minions, :agent_start_timeout_ms, 5_000) do
      0 ->
        []

      ms ->
        [executable!("sh"), "-c", @start_gate, "sh", executable!("tmux"), socket()] ++
          [start_channel(name), to_string(ms / 1000)]
    end
  end

  defp start_channel(name), do: "start-" <> name

  @doc "Lets a gated agent start. tmux remembers the signal if the agent is not yet waiting."
  def release_start(name),
    do: Command.run(executable!("tmux"), ["-L", socket(), "wait-for", "-S", start_channel(name)])

  def window_size(name) do
    case Command.run(
           "tmux",
           [
             "-L",
             socket(),
             "display-message",
             "-p",
             "-t",
             name,
             ~S(#{window_width}x#{window_height})
           ],
           timeout: 1000
         ) do
      {output, 0} ->
        case output |> String.trim() |> String.split("x") |> Enum.map(&Integer.parse/1) do
          [{cols, ""}, {rows, ""}] -> {cols, rows}
          _ -> nil
        end

      _ ->
        nil
    end
  end

  # Claude takes its prompt as an argument, so it needs no typed invocation. Inline, an
  # agent stays off the alternate screen so its output lands in tmux history for
  # scrollback. In fullscreen mode it owns the screen and the mouse, so clicks reach
  # its menus.
  defp agent_argv(%{agent: "claude"} = run, _cwd, hook_args) do
    if(fullscreen?(run),
      do: [],
      else: [executable!("env"), "CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1"]
    ) ++
      [executable!(claude_executable()), "--model", run.model, "--effort", run.effort] ++
      if(Map.get(run, :yolo, false), do: ["--dangerously-skip-permissions"], else: []) ++
      hook_args ++
      claude_prompt_args(run)
  end

  defp agent_argv(run, cwd, hook_args) do
    codex = executable!(codex_executable())

    [codex] ++
      if(fullscreen?(run), do: [], else: ["--no-alt-screen"]) ++
      Minions.Agents.LaunchOptions.permission_args(Map.get(run, :yolo, false)) ++
      hook_args ++
      [
        "--model",
        run.model,
        "-c",
        ~s(model_reasoning_effort="#{run.effort}"),
        "--enable",
        "multi_agent",
        "-C",
        cwd
      ]
  end

  defp fullscreen?(run), do: Map.get(run, :fullscreen, false) == true

  # tmux execs a multi-argument command directly, without a shell. Panes take TERM
  # from default-terminal, which overrides `new-session -e`. CODEX_* variables and
  # Claude Code's session markers are removed so a standalone agent discovers its
  # own tools rather than reusing a dashboard assistant's private transport or identity.
  # `env` reaches only this session, e.g. the GH_TOKEN of the gh identity it acts as.
  defp new_session(name, cwd, command, window_options, history_limit, env, on_failure) do
    tmux = executable!("tmux")

    args =
      ["-L", socket(), "-f", "/dev/null"] ++
        unset_codex_environment(tmux) ++
        ["set-option", "-g", "default-terminal", "xterm-256color", ";"] ++
        ["new-session", "-d", "-s", name, "-x", "120", "-y", "35", "-c", cwd] ++
        Enum.flat_map(env, fn {key, value} -> ["-e", "#{key}=#{value}"] end) ++
        Enum.map(command, &literal_argument/1) ++
        [";"] ++
        ["set-option", "-t", name, "history-limit", to_string(history_limit), ";"] ++
        window_options ++ ["set-option", "-t", name, "status", "off"]

    case Command.run(tmux, args) do
      {_, 0} -> :ok
      _ -> on_failure.()
    end
  end

  @claude_session_variables ~w(CLAUDECODE CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_SSE_PORT)

  # The server keeps the environment of whichever command started it.
  defp unset_codex_environment(tmux) do
    server =
      case Command.run(tmux, ["-L", socket(), "show-environment", "-g"]) do
        {output, 0} -> String.split(output, "\n")
        _ -> []
      end

    (server ++ Map.keys(System.get_env()))
    |> Enum.map(&(&1 |> String.split("=", parts: 2) |> hd() |> String.trim_leading("-")))
    |> Enum.filter(&(String.starts_with?(&1, "CODEX_") or &1 in @claude_session_variables))
    |> Enum.uniq()
    |> Enum.flat_map(&["set-environment", "-g", "-u", &1, ";"])
  end

  # tmux ends a command at any argument ending in ";" unless it is escaped as "\;".
  defp literal_argument(value) do
    if String.ends_with?(value, ";"),
      do: String.replace_suffix(value, ";", "\\;"),
      else: value
  end

  def alive?(name) do
    match?({_, 0}, Command.run("tmux", ["-L", socket(), "has-session", "-t", name]))
  end

  @doc "The exit code of a pane's command once it has ended, or nil. A signal maps to 128 + signal."
  def exit_code(name) do
    format = ~S(#{pane_dead}:#{pane_dead_status}:#{pane_dead_signal})

    case Command.run("tmux", ["-L", socket(), "display-message", "-p", "-t", name, format]) do
      {"1:" <> status, 0} ->
        case String.split(status, ":") do
          [code, ""] -> String.to_integer(code)
          ["", signal] -> 128 + signal_number(signal)
          _ -> nil
        end

      _ ->
        nil
    end
  end

  # macOS tmux names the signal ("int") where Linux tmux prints its number.
  @signal_numbers %{
    "hup" => 1,
    "int" => 2,
    "quit" => 3,
    "ill" => 4,
    "trap" => 5,
    "abrt" => 6,
    "fpe" => 8,
    "kill" => 9,
    "segv" => 11,
    "pipe" => 13,
    "alrm" => 14,
    "term" => 15
  }

  defp signal_number(signal) do
    case Integer.parse(signal) do
      {number, ""} -> number
      _ -> Map.get(@signal_numbers, String.downcase(signal), 0)
    end
  end

  @doc """
  The pane's copy-mode and alternate-screen flags. tmux history belongs to the main
  screen, so it is unrelated to an alternate-screen app such as vi.
  """
  def pane_state(name) do
    case Command.run(
           "tmux",
           [
             "-L",
             socket(),
             "display-message",
             "-p",
             "-t",
             name,
             ~S(#{pane_in_mode}#{alternate_on})
           ],
           timeout: 1000
         ) do
      {<<mode, alternate, _::binary>>, 0} ->
        %{scrolled_back: mode == ?1, alternate: alternate == ?1}

      _ ->
        %{scrolled_back: false, alternate: false}
    end
  end

  def stop(name) do
    case kill_session(["-L", socket()], name) do
      {_, 0} ->
        :ok

      _ ->
        if alive?(name), do: fail("stop_failed", "Unable to stop this tmux session."), else: :ok
    end
  end

  @doc """
  Kills a tmux session and every process started in it. kill-session alone only
  hangs up the panes, so nohup'd, detached, or HUP-ignoring processes kept running.
  """
  def kill_session(server, name, tmux \\ &Command.run("tmux", &1)) do
    pids =
      case tmux.(server ++ ["list-panes", "-s", "-t", name, "-F", ~S(#{pane_pid} #{pane_tty})]) do
        {output, 0} -> output |> pane_list() |> session_processes()
        _ -> []
      end

    result = tmux.(server ++ ["kill-session", "-t", name])
    terminate(pids)
    result
  end

  defp pane_list(output) do
    for line <- String.split(output, "\n", trim: true),
        [pid, "/dev/" <> tty] <- [String.split(line, " ")],
        {pid, ""} <- [Integer.parse(pid)],
        do: {pid, tty}
  end

  # A pane's processes are its shell's descendants plus anything still holding its tty.
  defp session_processes([]), do: []

  defp session_processes(panes) do
    processes =
      case Command.run("ps", ["-A", "-o", "pid=,ppid=,tty="]) do
        {output, 0} ->
          for line <- String.split(output, "\n", trim: true),
              [pid, ppid, tty] <- [String.split(line)],
              {pid, ""} <- [Integer.parse(pid)],
              {ppid, ""} <- [Integer.parse(ppid)],
              do: {pid, ppid, tty}

        _ ->
          []
      end

    ttys = MapSet.new(panes, &elem(&1, 1))

    roots =
      Enum.map(panes, &elem(&1, 0)) ++
        for {pid, _, tty} <- processes, MapSet.member?(ttys, tty), do: pid

    children = Enum.group_by(processes, &elem(&1, 1), &elem(&1, 0))
    own = String.to_integer(System.pid())

    roots
    |> descendants(children, MapSet.new())
    |> Enum.reject(&(&1 <= 1 or &1 == own))
  end

  defp descendants([], _children, seen), do: MapSet.to_list(seen)

  defp descendants([pid | rest], children, seen) do
    if MapSet.member?(seen, pid),
      do: descendants(rest, children, seen),
      else: descendants(Map.get(children, pid, []) ++ rest, children, MapSet.put(seen, pid))
  end

  defp terminate([]), do: :ok

  defp terminate(pids) do
    signal(pids, "TERM")

    case alive_after(pids, 20) do
      [] -> :ok
      survivors -> signal(survivors, "KILL")
    end
  end

  # Errors are expected: processes exit on their own, and other users' are off-limits.
  defp signal(pids, name), do: Command.run("kill", ["-" <> name | Enum.map(pids, &to_string/1)])

  defp alive_after(pids, 0), do: alive(pids)

  defp alive_after(pids, tries) do
    case alive(pids) do
      [] ->
        []

      _ ->
        Process.sleep(100)
        alive_after(pids, tries - 1)
    end
  end

  defp alive(pids) do
    {output, _} = Command.run("ps", ["-o", "pid=", "-p", Enum.join(pids, ",")])

    for line <- String.split(output, "\n", trim: true),
        {pid, ""} <- [Integer.parse(String.trim(line))],
        do: pid
  end

  def attach_command(name), do: "tmux -L #{socket()} attach-session -t #{name}"

  @doc "Where tmux puts the `-L` socket: its default per-user directory."
  def socket_path,
    do: Path.join([System.get_env("TMUX_TMPDIR") || "/tmp", "tmux-#{uid()}", socket()])

  def uid do
    with :none <- :persistent_term.get({__MODULE__, :uid}, :none) do
      {output, 0} = Command.run("id", ["-u"])
      uid = String.trim(output)
      :persistent_term.put({__MODULE__, :uid}, uid)
      uid
    end
  end

  @doc "argv for one browser attachment's tmux client; closing the client leaves tmux alive."
  def attach_argv(name, %{
        application_escape: application_escape,
        escape_time: escape_time,
        scrollbars: scrollbars?
      }) do
    # Freeze the selected range without moving its cursor or history viewport.
    drag_end =
      for table <- ["copy-mode", "copy-mode-vi"],
          arg <-
            ["bind-key", "-T", table, "MouseDragEnd1Pane"] ++
              ["send-keys", "-X", "copy-selection-no-clear", "-P", "\\;"] ++
              ["send-keys", "-X", "stop-selection", ";"],
          do: arg

    # Shift-click moves the far end of the frozen selection to the pointer and
    # keeps the end where the drag began. rectangle-off redraws the selection
    # at the cursor without moving it.
    extend =
      for table <- ["copy-mode", "copy-mode-vi"],
          arg <-
            ["bind-key", "-T", table, "S-MouseDown1Pane", "select-pane", "\\;"] ++
              ["send-keys", "-X", "other-end", "\\;"] ++
              ["send-keys", "-X", "rectangle-off", "\\;"] ++
              ["send-keys", "-X", "copy-selection-no-clear", "-P", "\\;"] ++
              ["send-keys", "-X", "stop-selection", ";"],
          do: arg

    # The second click selects the word at once. tmux delays DoubleClick until
    # a triple click is ruled out, so a quick copy would find nothing selected,
    # and the delayed binding would then reselect the word after the copy.
    no_double_click =
      for table <- ["root", "copy-mode", "copy-mode-vi"],
          arg <- ["unbind-key", "-q", "-T", table, "DoubleClick1Pane", ";"],
          do: arg

    selection =
      for table <- ["root", "copy-mode", "copy-mode-vi"],
          {gesture, command} <- [
            {"SecondClick1Pane", "select-word"},
            {"TripleClick1Pane", "select-line"}
          ],
          # Entering copy mode queues a redraw, and tmux drops the clipboard
          # write to a client with a redraw pending. Deferring the copy to
          # the next loop lets the redraw go first.
          arg <-
            ["bind-key", "-T", table, gesture] ++
              if(table == "root", do: ["copy-mode", "-H", "\\;"], else: []) ++
              ["send-keys", "-X", command, "\\;"] ++
              if(table == "root", do: ["run-shell", "-d", "0", "\\;"], else: []) ++
              ["send-keys", "-X", "copy-selection-no-clear", "-P", "\\;"] ++
              ["send-keys", "-X", "stop-selection", ";"],
          do: arg

    scrollbars =
      for {option, value} <- [
            {"pane-scrollbars", if(scrollbars?, do: "on", else: "off")},
            {"pane-scrollbars-position", "right"},
            {"pane-scrollbars-style", "fg=#94a3b8,bg=#1e293b,width=1,pad=0"}
          ],
          arg <- ["set-option", "-q", "-w", "-t", name, option, value, ";"],
          do: arg

    # Pass OSC 8 hyperlinks through to xterm.js, and wrap each redraw in synchronized
    # output so xterm.js paints whole frames instead of tearing across socket chunks.
    # appesc: the browser sends Esc as ESC O [, so tmux neither waits to tell Esc
    # from a sequence (500ms while a request is pending) nor reads Esc then a key as Meta.
    features = "xterm*:hyperlinks:sync" <> if(application_escape, do: ":appesc", else: "")
    # A fixed index keeps repeat attaches idempotent; tmux reads features when the
    # client attaches below.
    [executable!("tmux"), "-L", socket()] ++
      ["set-option", "-s", "extended-keys", "always", ";"] ++
      ["set-option", "-s", "extended-keys-format", "csi-u", ";"] ++
      ["set-option", "-s", "set-clipboard", "external", ";"] ++
      ["set-option", "-s", "escape-time", to_string(escape_time), ";"] ++
      ["set-option", "-s", "terminal-features[9]", features, ";"] ++
      drag_end ++
      extend ++
      ["set-option", "-t", name, "mouse", "on", ";"] ++
      scrollbars ++ no_double_click ++ selection ++ ["attach-session", "-t", name]
  end

  def stop_selection(name) do
    match?(
      {_, 0},
      Command.run(
        executable!("tmux"),
        ["-L", socket(), "send-keys", "-t", name, "-X", "stop-selection"],
        timeout: 1000
      )
    )
  rescue
    Minions.Workflow.Error -> false
  end

  def clear_selection(name, return_to_live? \\ false) do
    case Command.run(executable!("tmux"), [
           "-L",
           socket(),
           "send-keys",
           "-t",
           name,
           "-X",
           if(return_to_live?, do: "cancel", else: "clear-selection")
         ]) do
      {_, 0} -> :ok
      _ -> {:error, "Unable to clear terminal selection."}
    end
  end

  def clear_history(name) do
    # Cancel copy mode when present; tmux returns an error if already live.
    clear_selection(name, true)

    case Command.run(executable!("tmux"), ["-L", socket(), "clear-history", "-t", name]) do
      {_, 0} -> :ok
      _ -> {:error, "Unable to clear terminal scrollback."}
    end
  end

  # The pane's visible screen only, for a hover preview.
  def screen(name) do
    case Command.run(executable!("tmux"), ["-L", socket(), "capture-pane", "-p", "-t", name]) do
      {output, 0} -> {:ok, output}
      _ -> {:error, "The terminal preview is unavailable."}
    end
  end

  def history(name, ansi? \\ false) do
    args = [
      "-L",
      socket(),
      "capture-pane",
      "-p",
      "-J",
      "-S",
      "-",
      "-t",
      name
    ]

    case Command.run(executable!("tmux"), args ++ if(ansi?, do: ["-e"], else: [])) do
      {output, 0} -> {:ok, output}
      _ -> {:error, "Terminal history is unavailable."}
    end
  end

  def plain_prompt, do: Minions.Agents.LaunchOptions.guidance()

  # A plain session's prompt is just its instructions. A skill command leads, and
  # Codex reads the labeled instructions that follow it as part of the message.
  def invocation(%{skill: skill} = run) when skill in ["codex", "claude"], do: instructions(run)

  def invocation(run) do
    case instructions(run) do
      "" -> skill_invocation(run)
      text -> skill_invocation(run) <> " " <> text
    end
  end

  # A Claude slash command takes the rest of its line as the skill's arguments, so
  # the instructions go into the system prompt instead.
  defp claude_prompt_args(%{skill: skill} = run) when skill in ["codex", "claude"],
    do: Enum.reject([invocation(run)], &(&1 == ""))

  defp claude_prompt_args(run) do
    case instructions(run) do
      "" -> [skill_invocation(run)]
      text -> ["--append-system-prompt", text, skill_invocation(run)]
    end
  end

  # Shared Settings instructions followed by the run's additional instructions.
  def instructions(run) do
    inputs = Map.new(run.inputs, fn {key, value} -> {to_string(key), value} end)

    Minions.Agents.LaunchOptions.append_prompt(
      plain_prompt(),
      Minions.Agents.LaunchOptions.additional_prompt(inputs)
    )
  end

  @doc "The skill command and the arguments its template rendered when the run started."
  def skill_invocation(%{skill: skill, inputs: inputs} = run) do
    case Map.get(inputs, "arguments") || Map.get(inputs, :arguments) || "" do
      "" -> skill_prefix(run) <> skill
      arguments -> skill_prefix(run) <> skill <> " " <> arguments
    end
  end

  # Claude invokes plugin skills as slash commands; Codex mentions them with $.
  def skill_prefix(%{agent: "claude"}), do: "/"
  def skill_prefix(_run), do: "$"
end
