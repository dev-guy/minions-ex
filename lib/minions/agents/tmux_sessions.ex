defmodule Minions.Agents.TmuxSessions do
  @moduledoc "Discovers machine-wide tmux sockets, reporting inaccessible servers explicitly."
  import Minions.Workflow.Store
  alias Minions.Agents.{ActionRun, Runtime, Session, ShellSession}
  alias Minions.LocalGit.Command
  require Ash.Query

  @format Enum.join(
            ~W(#{session_id} #{session_name} #{session_created} #{session_attached} #{session_activity} #{pane_dead} #{pane_current_command} #{pane_current_path}),
            "\t"
          )

  def list(actor_id \\ nil) do
    agents = all(Session)
    shells = all(ShellSession)

    # Each agent session's harness key, so the page can show its label.
    harnesses =
      case Enum.map(agents, & &1.id) do
        [] ->
          %{}

        ids ->
          ActionRun
          |> Ash.Query.filter(session_id in ^ids)
          |> Ash.read!(authorize?: false)
          |> Map.new(&{&1.session_id, &1.agent})
      end

    # This authenticated local management view exposes owner labels, not user records.
    owners =
      (agents ++ shells)
      |> Enum.map(& &1.owner_id)
      |> Enum.uniq()
      |> Map.new(fn id ->
        {id, to_string(Ash.get!(Minions.Accounts.User, id, authorize?: false).email)}
      end)

    {socket_paths, unavailable} = sockets()

    results =
      Enum.map(socket_paths, fn socket ->
        case command("tmux", ["-S", socket, "list-panes", "-a", "-F", @format]) do
          {output, 0} ->
            os_user = socket_user(socket)

            sessions =
              output
              |> String.split("\n", trim: true)
              |> Enum.map(&String.split(&1, "\t", parts: 8))
              |> Enum.filter(&(length(&1) == 8))
              |> Enum.group_by(&Enum.at(&1, 0))
              |> Enum.map(fn {id, panes} ->
                [_, name, created, attached, activity | _] = hd(panes)

                record =
                  if Path.basename(socket) == Runtime.socket(),
                    do:
                      Enum.find(agents ++ shells, &(&1.tmux_name == name && is_nil(&1.closed_at)))

                key = {socket, id, created}

                %{
                  key: Enum.join(Tuple.to_list(key), ":"),
                  token: Phoenix.Token.sign(MinionsWeb.Endpoint, "tmux-stop", key),
                  name: name,
                  socket: socket,
                  user:
                    if(record,
                      do: owners[record.owner_id],
                      else: os_user
                    ),
                  os_user: os_user,
                  mine:
                    if(record,
                      do: record.owner_id == actor_id,
                      else: os_user == System.get_env("USER")
                    ),
                  checkout: panes |> Enum.map(&Enum.at(&1, 7)) |> Enum.uniq() |> Enum.join(", "),
                  command: panes |> Enum.map(&Enum.at(&1, 6)) |> Enum.uniq() |> Enum.join(", "),
                  status:
                    if(Enum.all?(panes, &(Enum.at(&1, 5) == "1")), do: "Stopped", else: "Running"),
                  attached: attached != "0",
                  panes: length(panes),
                  created: created,
                  last_activity_at: activity_at(activity),
                  app_session: app_session(record, harnesses)
                }
              end)

            {sessions, []}

          {output, _} ->
            if Regex.match?(~r/permission denied|operation not permitted/i, output),
              do:
                {[],
                 [
                   %{
                     socket: socket,
                     user: socket_user(socket),
                     error:
                       "Permission denied. Administrator access is required to list this user's sessions."
                   }
                 ]},
              else: {[], []}
        end
      end)

    sessions = Enum.flat_map(results, &elem(&1, 0))
    unavailable = unavailable ++ Enum.flat_map(results, &elem(&1, 1))
    %{sessions: Enum.sort_by(sessions, &{&1.socket, &1.name}), unavailable_servers: unavailable}
  end

  def stop(token) when is_binary(token) do
    with {:ok, {socket, id, created}} <-
           Phoenix.Token.verify(MinionsWeb.Endpoint, "tmux-stop", token, max_age: 3600),
         session when not is_nil(session) <-
           Enum.find(list().sessions, &(&1.key == Enum.join([socket, id, created], ":"))) do
      case Runtime.kill_session(["-S", socket], id, &command("tmux", &1)) do
        {_, 0} ->
          if Path.basename(socket) == Runtime.socket(), do: close_records(session.name)
          %{stopped: true}

        _ ->
          fail("stop_failed", "Could not stop this tmux session. Refresh and try again.")
      end
    else
      _ ->
        fail(
          "invalid_session",
          "This tmux session changed or the action expired. Refresh and try again."
        )
    end
  end

  def stop(_), do: fail("invalid_session", "Select a tmux session to stop.")

  def close_stale do
    close_matching(fn ->
      # Launches briefly have a saved record before tmux creates the session.
      cutoff = DateTime.add(now(), -60, :second)
      live = live_minions_names()

      for resource <- [Session, ShellSession],
          record <-
            resource
            |> Ash.Query.filter(is_nil(closed_at) and inserted_at < ^cutoff)
            |> Ash.read!(),
          not MapSet.member?(live, record.tmux_name),
          do: record
    end)
    |> then(&%{closed: &1})
  end

  @doc "The names of the sessions on the application's tmux server."
  def live_minions_names do
    case command("tmux", ["-L", Runtime.socket(), "list-sessions", "-F", ~S(#{session_name})]) do
      {output, 0} ->
        output |> String.split("\n", trim: true) |> MapSet.new()

      {"no server running on " <> _, 1} ->
        MapSet.new()

      {"error connecting to " <> detail, 1} ->
        if String.ends_with?(detail, " (No such file or checkout)"),
          do: MapSet.new(),
          else: fail("tmux_unavailable", "Could not verify the application's tmux server.")

      _ ->
        fail("tmux_unavailable", "Could not verify the application's tmux server.")
    end
  end

  defp app_session(nil, _harnesses), do: nil

  defp app_session(record, harnesses) do
    %{
      session_id: record.id,
      kind: if(match?(%Session{}, record), do: "agent", else: "shell"),
      agent: Map.get(harnesses, record.id),
      checkout_id: record.checkout_id,
      name: record.name
    }
  end

  defp close_records(name) do
    close_matching(
      fn ->
        for resource <- [Session, ShellSession],
            record <- all(resource),
            record.tmux_name == name && is_nil(record.closed_at),
            do: record
      end,
      "stopped"
    )
  end

  defp close_matching(records, reason \\ "interrupted") do
    transaction(fn ->
      Enum.map(records.(), &close_record(&1, reason))
    end)
    |> case do
      {:ok, ids} ->
        Enum.each(ids, &Phoenix.PubSub.broadcast(Minions.PubSub, "agent:#{&1}", :session_closed))
        length(ids)

      {:error, error} ->
        raise error
    end
  end

  defp close_record(record, reason) do
    timestamp = now()
    update(record, %{closed_at: timestamp})

    if match?(%Session{}, record) do
      if run = find(ActionRun, session_id: record.id) do
        if reason == "stopped" or run.status in ["starting", "running", "resetting"] do
          update(run, %{status: reason, finished_at: run.finished_at || timestamp})
        end
      end
    end

    record.id
  end

  defp sockets do
    case Application.get_env(:minions, :tmux_socket_paths) do
      nil -> discover_sockets()
      paths -> {paths, []}
    end
  end

  defp discover_sockets do
    roots =
      Application.get_env(:minions, :tmux_socket_roots) ||
        Enum.uniq([System.get_env("TMUX_TMPDIR") || "/tmp", System.tmp_dir!()])

    checkouts =
      roots
      |> Enum.flat_map(fn root -> Path.wildcard(Path.join(root, "tmux-*")) end)
      |> Enum.filter(&Regex.match?(~r/^tmux-\d+$/, Path.basename(&1)))

    results =
      Enum.map(checkouts, fn checkout ->
        case File.ls(checkout) do
          {:ok, names} ->
            {Enum.map(names, &Path.join(checkout, &1)), []}

          {:error, reason} ->
            {[],
             [
               %{
                 socket: checkout,
                 user: uid_user(String.replace_prefix(Path.basename(checkout), "tmux-", "")),
                 error:
                   "Cannot enumerate this user's tmux servers (#{reason}). Administrator access may be required."
               }
             ]}
        end
      end)

    explicit =
      case System.get_env("TMUX") do
        nil -> []
        value -> [value |> String.split(",") |> hd()]
      end

    {Enum.uniq(Enum.flat_map(results, &elem(&1, 0)) ++ explicit),
     Enum.flat_map(results, &elem(&1, 1))}
  end

  defp socket_user(socket) do
    case File.stat(socket) do
      {:ok, stat} -> uid_user(to_string(stat.uid))
      _ -> "Unknown OS user"
    end
  end

  defp uid_user(uid) do
    case command("id", ["-nu", uid]) do
      {name, 0} -> String.trim(name)
      _ -> "UID #{uid}"
    end
  end

  defp command(executable, args) do
    runner = Application.get_env(:minions, :tmux_command, &Command.run/3)
    runner.(executable, args, timeout: 5000)
  end

  # tmux's last-activity time for the session, as ISO 8601 UTC.
  defp activity_at(seconds) do
    with {unix, ""} <- Integer.parse(seconds),
         {:ok, at} <- DateTime.from_unix(unix) do
      DateTime.to_iso8601(at)
    else
      _ -> nil
    end
  end
end
