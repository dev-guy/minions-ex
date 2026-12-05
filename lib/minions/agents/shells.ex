defmodule Minions.Agents.Shells do
  @moduledoc "Independent, owner-scoped shells in known workspace directories."
  import Minions.Workflow.Store
  alias Minions.Agents.{DirectorySessions, Runtime, SessionColor, ShellSession, TerminalName}
  alias Minions.Workflow.{TmuxSettings, WorkingDirectory}
  require Ash.Query

  def execute("suggest_terminal_name", params, actor),
    do: %{
      name:
        generated_name(
          actor,
          params |> Map.get("exclude_name") |> List.wrap() |> Enum.filter(&is_binary/1)
        )
    }

  def execute("list_terminals", %{"directory_id" => directory_id}, actor) do
    sessions =
      ShellSession
      |> Ash.Query.filter(
        owner_id == ^actor.id and directory_id == ^directory_id and is_nil(closed_at)
      )
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!()

    %{terminals: Enum.map(sessions, &snapshot/1)}
  end

  def execute("open_terminal", %{"directory_id" => directory_id} = params, actor) do
    directory = get(WorkingDirectory, directory_id)

    if directory.removed_at,
      do: fail("directory_removed", "Restore this directory before opening a terminal.")

    info = Minions.LocalGit.Discovery.validate!(directory)
    Runtime.executable!("tmux")

    {:ok, session} =
      transaction(fn ->
        create(ShellSession, %{
          name: terminal_name(Map.get(params, "name"), actor),
          color: SessionColor.pick(DirectorySessions.open_colors(directory.id)),
          directory_id: directory.id,
          owner_id: actor.id,
          tmux_name: "shell-" <> Ash.UUID.generate()
        })
      end)

    try do
      :ok =
        Runtime.start_shell(
          session,
          info.path,
          TmuxSettings.current().history_limit,
          Minions.Integrations.GitHubIdentity.env(directory)
        )

      snapshot(session)
    rescue
      error ->
        Runtime.stop(session.tmux_name)
        update(session, %{closed_at: now()})
        reraise error, __STACKTRACE__
    end
  end

  def execute("attach_terminal", %{"session_id" => id}, actor) do
    session = owned!(id, actor.id)
    active!(session)

    token =
      Phoenix.Token.sign(MinionsWeb.Endpoint, "agent-terminal", %{
        session_id: session.id,
        owner_id: actor.id,
        kind: "shell"
      })

    Map.put(snapshot(session), :token, token)
  end

  def execute("stop_terminal", %{"session_id" => id}, actor),
    do: id |> owned!(actor.id) |> close!() |> snapshot()

  def execute(_, _, _), do: fail("invalid_action", "Invalid terminal action inputs.")

  def close!(session) do
    :ok = Runtime.stop(session.tmux_name)
    session = update(session, %{closed_at: session.closed_at || now()})
    Phoenix.PubSub.broadcast(Minions.PubSub, "agent:#{session.id}", :session_closed)
    session
  end

  def list(owner_id) do
    ShellSession
    |> Ash.Query.filter(owner_id == ^owner_id and is_nil(closed_at))
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!()
    |> SessionColor.assign_missing(&update(&1, %{color: &2}))
    |> Enum.map(&snapshot/1)
  end

  defp terminal_name(nil, actor), do: generated_name(actor)

  defp terminal_name(name, actor) when is_binary(name) do
    case String.trim(name) do
      "" -> generated_name(actor)
      name -> name
    end
  end

  defp terminal_name(name, _actor), do: name

  def generated_name(actor, excluded_names \\ []) do
    ShellSession
    |> Ash.Query.filter(owner_id == ^actor.id and is_nil(closed_at))
    |> Ash.read!()
    |> Enum.map(& &1.name)
    |> Enum.concat(excluded_names)
    |> TerminalName.generate()
  end

  def owned!(id, owner_id) do
    session = get(ShellSession, id)

    if session.owner_id != owner_id,
      do: fail("forbidden", "This terminal belongs to another account.")

    session
  end

  def active!(%{closed_at: nil}), do: :ok
  def active!(_), do: fail("session_closed", "This terminal is closed.")

  def snapshot(session) do
    %{
      session_id: session.id,
      name: session.name,
      color: session.color,
      directory_id: session.directory_id,
      inserted_at: session.inserted_at,
      closed: not is_nil(session.closed_at),
      status:
        if(is_nil(session.closed_at) && Runtime.alive?(session.tmux_name),
          do: "running",
          else: "ended"
        ),
      attach_command: Runtime.attach_command(session.tmux_name),
      tmux_name: session.tmux_name,
      tmux_socket: Runtime.socket_path()
    }
  end
end
