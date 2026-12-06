defmodule Minions.Agents.Actions do
  @moduledoc "Owner-scoped actions for coding sessions anchored to their original checkout."
  import Minions.Workflow.Store

  alias Minions.Agents.{
    ActionRun,
    Runtime,
    Session,
    SessionColor,
    Shells,
    SkillContext,
    SkillDefinition,
    SkillForm,
    SkillTemplate
  }

  alias Minions.Workflow.{
    AgentSettings,
    Reservation,
    WorkingDirectory,
    WorkItem,
    Repository,
    Ticket,
    TmuxSettings
  }

  require Ash.Query

  def run(operation, params, actor) do
    if is_nil(actor), do: fail("unauthorized", "Sign in to manage agent runs.")
    {:ok, execute(operation, params, actor)}
  rescue
    error in [Minions.Workflow.Error, Ash.Error.Invalid] -> {:error, error}
  end

  defp execute(operation, params, actor)
       when operation in [
              "list_terminals",
              "suggest_terminal_name",
              "open_terminal",
              "attach_terminal",
              "stop_terminal"
            ],
       do: Minions.Agents.Shells.execute(operation, params, actor)

  defp execute(operation, params, _actor)
       when operation in ["export_skills", "inspect_skill_import", "import_skills"],
       do: Minions.Agents.SkillTransfer.execute(operation, params)

  defp execute("list", _, actor) do
    {open, closed} =
      Session
      |> Ash.Query.filter(owner_id == ^actor.id)
      |> Ash.read!()
      |> Enum.split_with(&is_nil(&1.closed_at))

    # Closed sessions never get a color, so assigning one would recompute it on every poll.
    sessions = SessionColor.assign_missing(open, &update(&1, %{color: &2})) ++ closed

    occupied_directories =
      Session
      |> Ash.Query.filter(owner_id != ^actor.id and is_nil(closed_at))
      |> Ash.read!()
      |> Enum.map(& &1.directory_id)
      |> Enum.uniq()

    runs = index_by(ActionRun, :session_id, Enum.map(sessions, & &1.id))
    reservations = index_by(Reservation, :id, Enum.map(sessions, & &1.reservation_id))
    items = index_by(WorkItem, :id, Enum.map(Map.values(reservations), & &1.work_item_id))
    tickets = index_by(Ticket, :id, Enum.map(Map.values(items), & &1.ticket_id))

    %{
      occupied_directories: occupied_directories,
      runs:
        sessions
        |> Enum.map(fn session ->
          reservation = reservations[session.reservation_id]
          item = reservation && items[reservation.work_item_id]

          snapshot(
            session,
            refresh(session, runs[session.id]),
            item,
            item && tickets[item.ticket_id]
          )
        end)
        |> Enum.sort_by(& &1.inserted_at, :desc)
    }
  end

  defp execute("list_tmux_sessions", _, actor), do: Minions.Agents.TmuxSessions.list(actor.id)

  defp execute("close_stale_sessions", _, _), do: Minions.Agents.TmuxSessions.close_stale()

  defp execute("workspace_sessions", _, actor) do
    Map.put(execute("list", %{}, actor), :terminals, Shells.list(actor.id))
  end

  defp execute("update_session", %{"session_id" => id, "kind" => kind} = params, actor)
       when kind in ["agent", "shell"] do
    {session, snapshot} =
      if kind == "shell",
        do: {Shells.owned!(id, actor.id), &Shells.snapshot/1},
        else: {owned!(id, actor.id), &snapshot(&1, refresh(&1))}

    if session.closed_at, do: fail("session_closed", "This session is closed.")
    session |> update(session_changes(params)) |> snapshot.()
  end

  defp execute("preview_session", %{"session_id" => id, "kind" => kind}, actor)
       when kind in ["agent", "shell"] do
    session = if kind == "shell", do: Shells.owned!(id, actor.id), else: owned!(id, actor.id)
    if session.closed_at, do: fail("session_closed", "This session is closed.")

    case Runtime.screen(session.tmux_name) do
      {:ok, output} -> %{output: output}
      {:error, message} -> fail("preview_unavailable", message)
    end
  end

  # Suggests a name for the rename editor without saving it.
  defp execute("random_session_name", params, actor),
    do: %{name: Shells.generated_name(actor, List.wrap(params["current"]))}

  defp execute("stop_tmux_session", params, _),
    do: Minions.Agents.TmuxSessions.stop(params["token"])

  defp execute("skill_details", params, actor) do
    agent = agent(params)
    definition = SkillDefinition.by_key!(params["key"])
    base = launch_target(params) |> launch_context() |> skill_context()
    {context, options, warnings} = SkillContext.prepare(definition, base)

    %{
      profile: profile(definition.key, agent),
      fullscreen: fullscreen(actor, agent),
      context: context,
      defaults: SkillForm.defaults(definition, context),
      options: options,
      warnings: warnings
    }
  end

  # The invocation the form's current values would send, before shared instructions.
  defp execute("preview_skill", params, _) do
    definition = SkillDefinition.by_key!(params["key"])
    base = launch_target(params) |> launch_context() |> skill_context()
    SkillContext.check_requirements!(definition, base)
    {context, options, _} = SkillContext.prepare(definition, base, strict: true)
    values = SkillForm.validate!(definition, params["values"], context, options)
    arguments = SkillTemplate.render(definition.template, Map.merge(context, values))

    %{
      invocation:
        Runtime.skill_invocation(%{
          agent: agent(params),
          skill: definition.skill,
          inputs: %{"arguments" => arguments}
        })
    }
  end

  defp execute("start_skill", params, actor) do
    definition = SkillDefinition.by_key!(params["key"])

    unless definition.enabled,
      do: fail("skill_disabled", "Enable #{definition.label} in Settings before starting it.")

    start_run(
      actor,
      launch_target(params),
      definition.skill,
      definition.key,
      params,
      fn item, directory, info ->
        base = SkillContext.build(item, directory, info)
        SkillContext.check_requirements!(definition, base)
        {context, options, _} = SkillContext.prepare(definition, base, strict: true)
        values = SkillForm.validate!(definition, params["values"], context, options)

        %{
          skill_key: definition.key,
          label: definition.label,
          values: values,
          context: Map.take(context, SkillContext.dependencies(definition)),
          arguments: SkillTemplate.render(definition.template, Map.merge(context, values)),
          branch: info.branch,
          pr_url: context["pr.url"],
          repository: context["repository"],
          work_item_id: item && item.id
        }
      end
    )
  end

  defp execute("codex_details", _, actor) do
    %{
      profile: profile("plain", "codex"),
      fullscreen: fullscreen(actor, "codex"),
      prompt: Runtime.plain_prompt()
    }
  end

  defp execute("start_codex", %{"work_item_id" => id} = params, actor) do
    params = Map.put(params, "agent", "codex")

    start_run(actor, id, "codex", "plain", params, fn item, _directory, info ->
      %{
        branch: info.branch,
        repository: get(Repository, item.repository_id).name,
        work_item_id: item.id
      }
    end)
  end

  defp execute("start_codex", %{"directory_id" => id} = params, actor) do
    params = Map.put(params, "agent", "codex")

    start_run(actor, {:directory, id}, "codex", "plain", params, fn _item, _directory, info ->
      %{branch: info.branch, repository: Map.get(info, :name)}
    end)
  end

  defp execute("claude_details", _, actor) do
    %{
      profile: profile("plain", "claude"),
      fullscreen: fullscreen(actor, "claude"),
      prompt: Runtime.plain_prompt()
    }
  end

  defp execute("start_claude", %{"work_item_id" => id} = params, actor) do
    params = Map.put(params, "agent", "claude")

    start_run(actor, id, "claude", "plain", params, fn item, _directory, info ->
      %{
        branch: info.branch,
        repository: get(Repository, item.repository_id).name,
        work_item_id: item.id
      }
    end)
  end

  defp execute("start_claude", %{"directory_id" => id} = params, actor) do
    params = Map.put(params, "agent", "claude")

    start_run(actor, {:directory, id}, "claude", "plain", params, fn _item, _directory, info ->
      %{branch: info.branch, repository: Map.get(info, :name)}
    end)
  end

  defp execute("retry", %{"session_id" => id} = params, actor) do
    {:ok, {session, run}} =
      transaction(fn ->
        session = owned!(id, actor.id)
        active!(session)
        run = refresh(session)

        if run.status in ["starting", "resetting"] &&
             Minions.Agents.Terminal.resetting?(session.id),
           do: fail("agent_busy", "This action is already being prepared.")

        reservation = session.reservation_id && get(Reservation, session.reservation_id)
        item = reservation && get(WorkItem, reservation.work_item_id)
        directory = get(WorkingDirectory, session.directory_id)

        # Restarting relies on Codex's own screen; start a new Claude session instead.
        if run.agent == "claude",
          do: fail("retry_unsupported", "Start a new Claude session instead.")

        if directory.removed_at,
          do: fail("directory_removed", "Restore this directory before retrying Codex.")

        info = Minions.LocalGit.Discovery.validate!(directory)

        if run.skill not in ["codex", "claude"] do
          unless Map.has_key?(run.inputs, "arguments"),
            do: fail("retry_unsupported", "Start a new session for this action instead.")

          stored = run.inputs["context"] || %{}

          current =
            item
            |> SkillContext.build(directory, info)
            |> SkillContext.resolve!(Map.keys(stored))

          if Enum.any?(stored, fn {key, value} -> current[key] != value end),
            do:
              fail(
                "target_changed",
                "The checkout's ticket, branch, PR or release changed. Start a new action instead."
              )
        end

        settings = %{model: run.model, effort: run.effort}

        additional_prompt =
          Minions.Agents.LaunchOptions.additional_prompt(
            Map.put_new(params, "additional_prompt", run.inputs["additional_prompt"] || "")
          )

        run =
          update(run, %{
            status: "resetting",
            model: settings.model,
            effort: settings.effort,
            inputs: Map.put(run.inputs, "additional_prompt", additional_prompt),
            error: nil,
            finished_at: nil
          })

        {session, run}
      end)

    {:ok, terminal} = Minions.Agents.Terminal.ensure(session)

    case Minions.Agents.Terminal.retry(terminal, run) do
      :ok ->
        snapshot(session, run)

      {:error, message} ->
        finish_retry(run.id, {:error, message})
        fail("retry_failed", message)
    end
  end

  defp execute("attach", %{"session_id" => id}, actor) do
    session = owned!(id, actor.id)
    active!(session)
    run = refresh(session)

    token =
      Phoenix.Token.sign(MinionsWeb.Endpoint, "agent-terminal", %{
        session_id: session.id,
        owner_id: actor.id
      })

    Map.merge(snapshot(session, run), %{token: token})
  end

  defp execute("stop", %{"session_id" => id}, actor) do
    case transaction(fn ->
           {session, run} = id |> owned!(actor.id) |> close!()
           snapshot(session, run)
         end) do
      {:ok, snapshot} -> snapshot
      {:error, error} -> raise error
    end
  end

  defp execute(_, _, _), do: fail("invalid_action", "Invalid agent action inputs.")

  defp session_changes(%{"name" => name}) when is_binary(name) do
    case String.trim(name) do
      "" -> fail("invalid_name", "Enter a session name.")
      name -> %{name: name}
    end
  end

  defp session_changes(%{"color" => color}) do
    if SessionColor.valid?(color),
      do: %{color: color},
      else: fail("invalid_color", "Choose a color from the palette.")
  end

  defp session_changes(_), do: fail("invalid_action", "Invalid session changes.")

  defp agent(params) do
    case Map.get(params, "agent", "codex") do
      agent when agent in ["codex", "claude"] -> agent
      _ -> fail("invalid_agent", "Choose Codex or Claude.")
    end
  end

  # Each agent keeps its own settings; Codex profiles keep their original names.
  def profile_name("plain", agent), do: agent
  def profile_name(base, "codex"), do: base
  def profile_name(base, "claude"), do: "claude_" <> base

  # A skill without its own settings uses the plain agent's.
  defp profile(base, agent) do
    settings =
      find(AgentSettings, name: profile_name(base, agent)) ||
        (base != "plain" && find(AgentSettings, name: profile_name("plain", agent)))

    %{
      model: if(settings, do: settings.model, else: default_model(agent)),
      effort: if(settings, do: settings.effort, else: default_effort(agent))
    }
  end

  # The user's last fullscreen choice for each agent prefills its next launch.
  defp fullscreen(actor, agent), do: Map.get(actor, fullscreen_field(agent), false)

  defp remember_fullscreen!(actor, agent, value) do
    field = fullscreen_field(agent)

    if Map.get(actor, field) != value,
      do: Ash.update!(actor, %{field => value}, action: :update_fullscreen, actor: actor)
  end

  # A model or effort changed at a skill's launch becomes that skill's setting for
  # later runs. Plain sessions don't save: their settings are every unsaved skill's fallback.
  defp remember_profile!("plain", _agent, _configured, _settings), do: :ok

  defp remember_profile!(base, agent, configured, settings) do
    if {configured.model, configured.effort} != {settings.model, settings.effort} do
      name = profile_name(base, agent)

      upsert(AgentSettings, [name: name], %{
        name: name,
        model: settings.model,
        effort: settings.effort
      })
    end
  end

  defp fullscreen_field("codex"), do: :codex_fullscreen
  defp fullscreen_field("claude"), do: :claude_fullscreen

  defp default_model("claude"), do: "claude-opus-5-5"
  defp default_model("codex"), do: "gpt-6.1-sol"

  defp default_effort("claude"), do: "medium"
  defp default_effort("codex"), do: "high"

  defp start_run(actor, item_id, skill, profile_base, params, inputs_for) do
    agent = agent(params)
    configured = profile(profile_base, agent)

    settings =
      configured
      |> Map.put(:fullscreen, fullscreen(actor, agent))
      |> Minions.Agents.LaunchOptions.resolve(params)

    # Claude's CLI has no "ultra" effort.
    if agent == "claude" and settings.effort not in ~w(low medium high xhigh max),
      do: fail("invalid_effort", "Choose a reasoning effort Claude supports.")

    additional_prompt = Minions.Agents.LaunchOptions.additional_prompt(params)
    Enum.each(["tmux", Runtime.agent_executable(agent)], &Runtime.executable!/1)
    # Prepared before the session exists so its launch ID is saved with it.
    notifications = Minions.Agents.Notifications.launch(agent)

    {session, run, cwd} =
      case transaction(fn ->
             {item, reservation, directory} = launch_context(item_id)

             if directory.removed_at,
               do:
                 fail(
                   "directory_removed",
                   "Restore this directory before starting #{Runtime.agent_name(agent)}."
                 )

             if item && item.preparation == "running",
               do: fail("preparation_running", "Wait for branch preparation to finish.")

             info = Minions.LocalGit.Discovery.validate!(directory)

             inputs =
               item
               |> inputs_for.(directory, info)
               |> Map.put(:additional_prompt, additional_prompt)

             Minions.Agents.Harness.remember_model!(settings.model, agent)

             session =
               create(Session, %{
                 reservation_id: reservation && reservation.id,
                 directory_id: directory.id,
                 owner_id: actor.id,
                 color:
                   SessionColor.pick(Minions.Agents.DirectorySessions.open_colors(directory.id)),
                 tmux_name: "agent-" <> Ash.UUID.generate(),
                 launch_id: notifications && notifications.launch_id
               })

             run =
               create(ActionRun, %{
                 session_id: session.id,
                 skill: skill,
                 agent: agent,
                 model: settings.model,
                 effort: settings.effort,
                 yolo: settings.yolo,
                 fullscreen: settings.fullscreen,
                 inputs: inputs
               })

             remember_fullscreen!(actor, agent, settings.fullscreen)
             remember_profile!(profile_base, agent, configured, settings)

             {session, run, directory.path}
           end) do
        {:ok, data} -> data
        {:error, error} -> raise error
      end

    history_limit = TmuxSettings.current().history_limit

    try do
      case transaction(fn ->
             current = get(Session, session.id)
             active!(current)

             :ok =
               Runtime.start(
                 current,
                 run,
                 cwd,
                 history_limit,
                 identity_env(current) ++ ((notifications && notifications.env) || []),
                 (notifications && notifications.args) || []
               )

             {:ok, terminal} = Minions.Agents.Terminal.ensure(current)

             # Claude starts with its prompt; Codex has it typed once its screen is ready.
             run =
               if agent == "claude",
                 do: update(run, %{status: "running"}),
                 else:
                   tap(run, fn run ->
                     :ok = Minions.Agents.Terminal.start_action(terminal, run)
                   end)

             snapshot(current, run)
           end) do
        {:ok, snapshot} -> snapshot
        {:error, error} -> raise error
      end
    rescue
      error ->
        Runtime.stop(session.tmux_name)
        update(session, %{closed_at: now()})

        update(run, %{
          status: "failed",
          error:
            "Unable to launch #{Runtime.agent_name(agent)}. Check tmux and #{Runtime.agent_name(agent)} installation.",
          finished_at: now()
        })

        reraise error, __STACKTRACE__
    end
  end

  # Skill actions run on a ticket's reserved checkout, or on any directory when
  # launched without one.
  defp launch_target(%{"work_item_id" => id}) when is_binary(id), do: id
  defp launch_target(%{"directory_id" => id}) when is_binary(id), do: {:directory, id}
  defp launch_target(_), do: fail("invalid_target", "Choose a directory to start this action.")

  # The workspace values a skill form starts from, read from the checkout as a start would.
  defp skill_context({item, _reservation, directory}),
    do: SkillContext.build(item, directory, Minions.LocalGit.Discovery.validate!(directory))

  defp launch_context({:directory, id}) do
    reservation = find(Reservation, directory_id: id, released_at: nil)
    item = reservation && get(WorkItem, reservation.work_item_id)
    {item, nil, get(WorkingDirectory, id)}
  end

  defp launch_context(item_id) do
    item = get(WorkItem, item_id)

    reservation =
      find(Reservation, work_item_id: item.id, released_at: nil) ||
        fail("not_reserved", "Reserve a directory first.")

    {item, reservation, get(WorkingDirectory, reservation.directory_id)}
  end

  def close!(session) do
    :ok = Runtime.stop(session.tmux_name)
    session = update(session, %{closed_at: session.closed_at || now()})
    run = find(ActionRun, session_id: session.id)
    run = update(run, %{status: "stopped", finished_at: run.finished_at || now()})
    Phoenix.PubSub.broadcast(Minions.PubSub, "agent:#{session.id}", :session_closed)
    {session, run}
  end

  @doc """
  Closes an agent session whose agent exited cleanly: records the run's outcome
  while the dead pane still holds the exit status, then removes the tmux session.
  """
  def close_exited!(id) do
    case find(Session, id: id) do
      nil ->
        :ok

      session ->
        refresh(session)
        :ok = Runtime.stop(session.tmux_name)
        update(session, %{closed_at: session.closed_at || now()})
        :ok
    end
  end

  @doc "Marks an agent session closed once its tmux session is gone."
  def mark_gone!(id) do
    case find(Session, id: id) do
      nil ->
        :ok

      session ->
        refresh(session)
        if is_nil(session.closed_at), do: update(session, %{closed_at: now()})
        :ok
    end
  end

  def owned!(id, owner_id) do
    session = get(Session, id)

    if session.owner_id != owner_id,
      do: fail("forbidden", "This agent session belongs to another account.")

    session
  end

  def active!(session) do
    if session.closed_at,
      do: fail("session_closed", "This agent session is closed.")

    :ok
  end

  def refresh(session), do: refresh(session, find(ActionRun, session_id: session.id))

  defp refresh(session, run) do
    cond do
      run.status in ["starting", "resetting"] ->
        if DateTime.diff(now(), run.updated_at) > 35 &&
             !Minions.Agents.Terminal.resetting?(session.id),
           do:
             update(run, %{
               status: "failed",
               error: "Action preparation was interrupted. Retry explicitly to start again."
             }),
           else: run

      run.status in ["starting", "running"] ->
        case Runtime.exit_code(session.tmux_name) do
          0 ->
            update(run, %{status: "exited", finished_at: now()})

          code when is_integer(code) ->
            update(run, %{
              status: "failed",
              error:
                "#{Runtime.agent_name(run.agent)} exited with an error. See its terminal output.",
              finished_at: now()
            })

          _ ->
            if Runtime.alive?(session.tmux_name),
              do: run,
              else: update(run, %{status: "interrupted", finished_at: now()})
        end

      true ->
        run
    end
  end

  def finish_retry(id, :ok), do: update(get(ActionRun, id), %{status: "running", error: nil})

  def finish_retry(id, {:error, message}),
    do: update(get(ActionRun, id), %{status: "failed", error: message})

  # An agent acts as its work item's gh identity, else its directory's.
  defp identity_env(session) do
    reservation = session.reservation_id && get(Reservation, session.reservation_id)

    Minions.Integrations.GitHubIdentity.env(
      if reservation,
        do: get(WorkItem, reservation.work_item_id),
        else: get(WorkingDirectory, session.directory_id)
    )
  end

  defp index_by(resource, field, values) do
    case values |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] ->
        %{}

      values ->
        resource
        |> Ash.Query.filter(^[{field, [in: values]}])
        |> Ash.read!()
        |> Map.new(&{Map.fetch!(&1, field), &1})
    end
  end

  defp snapshot(session, run) do
    reservation = session.reservation_id && get(Reservation, session.reservation_id)
    item = reservation && get(WorkItem, reservation.work_item_id)
    snapshot(session, run, item, item && get(Ticket, item.ticket_id))
  end

  defp snapshot(session, run, item, ticket) do
    %{
      id: run.id,
      session_id: session.id,
      name: session.name,
      color: session.color,
      reservation_id: session.reservation_id,
      work_item_id: item && item.id,
      directory_id: session.directory_id,
      ticket: ticket && %{identifier: ticket.identifier, url: ticket.url, title: ticket.title},
      status: run.status,
      skill: run.skill,
      agent: run.agent,
      inputs: run.inputs,
      model: run.model,
      effort: run.effort,
      yolo: run.yolo,
      error: run.error,
      inserted_at: run.inserted_at,
      finished_at: run.finished_at,
      closed: not is_nil(session.closed_at),
      attach_command: Runtime.attach_command(session.tmux_name),
      tmux_name: session.tmux_name,
      tmux_socket: Runtime.socket_path()
    }
  end
end
