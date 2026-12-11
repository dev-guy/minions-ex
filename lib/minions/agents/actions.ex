defmodule Minions.Agents.Actions do
  @moduledoc "Owner-scoped actions for coding sessions anchored to their original checkout."
  import Minions.Workflow.Store

  alias Minions.Agents.{
    ActionRun,
    Harnesses,
    Notification,
    Runtime,
    Session,
    SessionColor,
    Shells,
    ShellSession,
    SkillContext,
    SkillDefinition,
    SkillForm,
    SkillTemplate
  }

  alias Minions.Workflow.{
    Reservation,
    Checkout,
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

    occupied_checkouts =
      Session
      |> Ash.Query.filter(owner_id != ^actor.id and is_nil(closed_at))
      |> Ash.read!()
      |> Enum.map(& &1.checkout_id)
      |> Enum.uniq()

    runs = index_by(ActionRun, :session_id, Enum.map(sessions, & &1.id))
    reservations = index_by(Reservation, :id, Enum.map(sessions, & &1.reservation_id))
    items = index_by(WorkItem, :id, Enum.map(Map.values(reservations), & &1.work_item_id))
    tickets = index_by(Ticket, :id, Enum.map(Map.values(items), & &1.ticket_id))

    %{
      occupied_checkouts: occupied_checkouts,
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

  defp execute("checkout_conversations", %{"checkout_id" => id} = params, actor) do
    checkout = get(Checkout, id)
    offset = params["offset"] || 0
    unless is_integer(offset) and offset >= 0, do: fail("invalid_offset", "Invalid session page.")

    agents =
      for {session, run, _, at} = entry <- conversations(id, actor),
          run.status != "stopped" or params["include_stopped"] == true,
          do: {at, session.id, {:agent, entry}}

    owner_id = actor.id

    shells =
      ShellSession
      |> Ash.Query.filter(checkout_id == ^id and owner_id == ^owner_id and is_nil(closed_at))
      |> Ash.read!()
      |> Enum.filter(&Runtime.alive?(&1.tmux_name))
      |> Enum.map(&{&1.inserted_at, &1.id, {:shell, &1}})

    entries =
      (agents ++ shells)
      |> Enum.sort_by(fn {at, id, _} -> {DateTime.to_unix(at, :microsecond), id} end, :desc)
      |> Enum.drop(offset)
      |> Enum.take(11)

    rows = for {_, _, entry} <- Enum.take(entries, 10), do: conversation_row(checkout, entry)
    %{rows: rows, has_more: length(entries) > 10}
  end

  # The inbox's lookup: each session's conversation as its newest launch, which
  # is the one that opens or resumes.
  defp execute("session_conversations", %{"session_ids" => ids}, actor) when is_list(ids) do
    ids = ids |> Enum.filter(&match?({:ok, _}, Ecto.UUID.cast(&1))) |> Enum.take(50)
    %{rows: session_conversations(ids, actor)}
  end

  defp execute("resume_conversation", %{"session_id" => id} = params, actor) do
    source = owned!(id, actor.id)
    # Serialize per checkout and owner, including double clicks from different tabs.
    :global.trans({{__MODULE__, actor.id, source.checkout_id}, self()}, fn ->
      resume_conversation!(source, Map.take(params, ["model", "effort", "yolo"]), actor)
    end)
  end

  # Each live tmux session, with its conversation when it's the actor's ended
  # harness session and can resume. A running pane means the harness is still
  # going, so only stopped sessions are looked up.
  defp execute("list_tmux_sessions", _, actor) do
    listing = Minions.Agents.TmuxSessions.list(actor.id)

    ids =
      for %{status: "Stopped", app_session: %{kind: "agent", session_id: id}} <- listing.sessions,
          do: id

    resumable =
      for row <- session_conversations(ids, actor),
          row.conversation_action == "resume",
          into: %{},
          do: {row.for_session_id, row}

    sessions =
      Enum.map(listing.sessions, fn session ->
        id = session.app_session && session.app_session.session_id
        Map.put(session, :conversation, resumable[id])
      end)

    %{listing | sessions: sessions}
  end

  # A page of the actor's harness sessions that tmux no longer lists and that
  # can resume, newest first. The cursor counts the launches scanned so far, so
  # each page reads only as much history as it needs. The Sessions table's
  # filters apply here, so a match on a later page still fills this one: the
  # page matches checkout, pull request and the reserving ticket by the
  # checkout IDs it sends, and session name and the session's own ticket here.
  defp execute("closed_sessions", params, actor) do
    cursor = params["cursor"] || 0
    unless is_integer(cursor) and cursor >= 0, do: fail("invalid_cursor", "Invalid session page.")

    filters = %{
      checkout_ids: uuid_list(params["checkout_ids"]),
      name: needle(params["name"]),
      ticket: needle(params["ticket"]),
      ticket_text: needle(params["ticket_text"]),
      ticket_checkout_ids: uuid_list(params["ticket_checkout_ids"]) || []
    }

    live = Minions.Agents.TmuxSessions.live_minions_names()
    {rows, next} = closed_page(actor, live, filters, cursor, [], %{})
    %{sessions: Enum.map(rows, &closed_session(&1, actor)), next_cursor: next}
  end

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
    harness = skill_harness!(params)
    definition = params["key"] |> SkillDefinition.by_key!() |> allowed!(harness)
    base = launch_target(params) |> launch_context() |> skill_context()
    {context, options, warnings} = SkillContext.prepare(definition, base)

    %{
      profile: profile(definition.key, harness),
      fullscreen: fullscreen(actor, harness.key),
      context: context,
      defaults: SkillForm.defaults(definition, context),
      options: options,
      warnings: warnings
    }
  end

  # The invocation the form's current values would send, before shared instructions.
  defp execute("preview_skill", params, _) do
    harness = skill_harness!(params)
    definition = params["key"] |> SkillDefinition.by_key!() |> allowed!(harness)
    base = launch_target(params) |> launch_context() |> skill_context()
    SkillContext.check_requirements!(definition, base)
    {context, options, _} = SkillContext.prepare(definition, base, strict: true)
    values = SkillForm.validate!(definition, params["values"], context, options)
    arguments = SkillTemplate.render(definition.template, Map.merge(context, values))

    %{
      invocation:
        Runtime.skill_invocation(
          %{skill: definition.skill, inputs: %{"arguments" => arguments}},
          harness
        )
    }
  end

  # The command line a launch with the form's current settings would run, and
  # what would then be typed into a harness that takes its prompt that way.
  # Nothing starts and nothing is saved.
  defp execute("preview_command", params, actor) do
    {harness, skill, inputs} =
      case params["key"] do
        nil ->
          {harness!(params), "plain", %{}}

        key ->
          harness = skill_harness!(params)
          definition = key |> SkillDefinition.by_key!() |> allowed!(harness)
          base = launch_target(params) |> launch_context() |> skill_context()
          SkillContext.check_requirements!(definition, base)
          {context, options, _} = SkillContext.prepare(definition, base, strict: true)
          values = SkillForm.validate!(definition, params["values"], context, options)
          arguments = SkillTemplate.render(definition.template, Map.merge(context, values))
          {harness, definition.skill, %{"arguments" => arguments}}
      end

    settings = launch_settings(actor, harness, params["key"] || "plain", params)
    {_item, _reservation, checkout} = params |> launch_target() |> launch_context()

    run =
      Map.merge(settings, %{
        agent: harness.key,
        skill: skill,
        inputs:
          Map.put(
            inputs,
            "additional_prompt",
            Minions.Agents.LaunchOptions.additional_prompt(params)
          )
      })

    hooks = Minions.Agents.Notifications.launch(harness.key)
    argv = Runtime.agent_argv(run, checkout.path, (hooks && hooks.args) || [])

    typed =
      case Harnesses.adapter!(harness.key).prompt_delivery() do
        :argv -> ""
        {:typed, _} -> Runtime.invocation(run)
      end

    %{command: Enum.map_join(argv, " ", &shell_word/1), typed: typed}
  end

  defp execute("start_skill", params, actor) do
    harness = skill_harness!(params)
    definition = params["key"] |> SkillDefinition.by_key!() |> allowed!(harness)

    unless definition.enabled,
      do: fail("skill_disabled", "Enable #{definition.label} in Settings before starting it.")

    start_run(
      actor,
      launch_target(params),
      definition.skill,
      definition.key,
      params,
      fn item, checkout, info ->
        base = SkillContext.build(item, checkout, info)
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

  defp execute("harness_details", params, actor) do
    harness = harness!(params)

    %{
      profile: profile("plain", harness),
      fullscreen: fullscreen(actor, harness.key),
      prompt: Runtime.plain_prompt()
    }
  end

  # A plain run's skill is "plain".
  defp execute("start_harness", %{"work_item_id" => id} = params, actor) do
    start_run(actor, id, "plain", "plain", params, fn item, _checkout, info ->
      %{
        branch: info.branch,
        repository: get(Repository, item.repository_id).name,
        work_item_id: item.id
      }
    end)
  end

  defp execute("start_harness", %{"checkout_id" => id} = params, actor) do
    start_run(actor, {:checkout, id}, "plain", "plain", params, fn _item, _checkout, info ->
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
        checkout = get(Checkout, session.checkout_id)

        label = Harnesses.label(run.agent)

        # Restarting in place relies on the agent's own commands, such as /clear.
        unless Harnesses.get(run.agent) && Harnesses.capabilities(run.agent).retry,
          do: fail("retry_unsupported", "Start a new #{label} session instead.")

        if checkout.removed_at,
          do: fail("checkout_removed", "Restore this checkout before retrying #{label}.")

        info = Minions.LocalGit.Discovery.validate!(checkout)

        unless Runtime.plain?(run) do
          unless Map.has_key?(run.inputs, "arguments"),
            do: fail("retry_unsupported", "Start a new session for this action instead.")

          stored = run.inputs["context"] || %{}

          current =
            item
            |> SkillContext.build(checkout, info)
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

  # No default: a missing, unknown or disabled harness fails.
  defp harness!(params), do: Harnesses.enabled!(params["harness"])

  defp skill_harness!(params) do
    harness = harness!(params)

    unless Harnesses.capabilities(harness.key).skills,
      do: fail("harness_not_supported", "#{harness.label} can't run skills.")

    harness
  end

  # An empty allowlist means every harness.
  defp allowed!(definition, harness) do
    unless definition.harnesses == [] or harness.key in definition.harnesses do
      labels = Enum.map_join(definition.harnesses, ", ", &Harnesses.label/1)

      fail(
        "harness_not_allowed",
        "#{definition.label} runs only on #{labels}. Choose one of those."
      )
    end

    definition
  end

  # A skill without its own settings uses the plain harness's, then the harness's defaults.
  defp profile(base, harness), do: Minions.Agents.Profiles.resolve(harness, base)

  # The user's last fullscreen choice for each harness prefills its next launch.
  defp fullscreen(actor, key), do: key in (actor.fullscreen_harnesses || [])

  defp remember_fullscreen!(actor, key, value) do
    current = actor.fullscreen_harnesses || []

    if key in current != value do
      harnesses = if value, do: current ++ [key], else: List.delete(current, key)

      Ash.update!(actor, %{fullscreen_harnesses: harnesses},
        action: :update_fullscreen,
        actor: actor
      )
    end
  end

  # A model or effort changed at a skill's launch becomes that skill's setting for
  # later runs. Plain sessions don't save: their settings are every unsaved skill's fallback.
  defp remember_profile!("plain", _harness, _configured, _settings), do: :ok

  defp remember_profile!(base, harness, configured, settings) do
    if {configured.model, configured.effort} != {settings.model, settings.effort},
      do: Minions.Agents.Profiles.save!(harness, base, settings.model, settings.effort)
  end

  # Correlate only IDs already accepted by the launch-scoped hook ingester.
  # A resumed launch keeps its target even if it hasn't emitted a hook yet.
  defp conversations(checkout_id, actor) do
    checkout_id
    |> launches(actor)
    |> newest_launches()
    |> Enum.sort_by(
      fn {session, _, _, last} ->
        {DateTime.to_unix(last, :microsecond), session.id}
      end,
      :desc
    )
  end

  @closed_page_size 25
  @closed_scan_size 100

  # Scans the actor's launches newest first from the cursor until a page and one
  # more row are found, caching each checkout's launches along the way.
  defp closed_page(actor, live, filters, cursor, found, checkouts) do
    owner_id = actor.id

    query =
      Session
      |> Ash.Query.filter(owner_id == ^owner_id and not is_nil(checkout_id))

    query =
      if ids = filters.checkout_ids,
        do: Ash.Query.filter(query, checkout_id in ^ids),
        else: query

    chunk =
      query
      |> Ash.Query.sort(inserted_at: :desc, id: :desc)
      |> Ash.Query.offset(cursor)
      |> Ash.Query.limit(@closed_scan_size)
      |> Ash.read!()

    {found, checkouts} =
      chunk
      |> Enum.with_index(cursor)
      |> Enum.reduce_while({found, checkouts}, fn {session, index}, {found, checkouts} ->
        if length(found) > @closed_page_size do
          {:halt, {found, checkouts}}
        else
          {row, checkouts} = closed_row(session, actor, live, checkouts)
          keep = row && closed_match?(row, filters)
          {:cont, {if(keep, do: [{index, row} | found], else: found), checkouts}}
        end
      end)

    cond do
      length(found) > @closed_page_size ->
        [_extra | rest] = found
        [{last, _} | _] = rest
        {rest |> Enum.reverse() |> Enum.map(&elem(&1, 1)), last + 1}

      length(chunk) < @closed_scan_size ->
        {found |> Enum.reverse() |> Enum.map(&elem(&1, 1)), nil}

      true ->
        closed_page(actor, live, filters, cursor + @closed_scan_size, found, checkouts)
    end
  end

  defp closed_match?(row, filters) do
    contains?([row.name, row.tmux_name], filters.name) and
      ticket_match?(row, filters)
  end

  # The session's own ticket, or the ticket reserving its checkout, which the
  # page matched into ticket_checkout_ids.
  defp ticket_match?(_row, %{ticket: nil, ticket_text: nil}), do: true

  defp ticket_match?(row, filters) do
    own =
      case row.ticket do
        nil ->
          false

        ticket ->
          contains?([ticket.identifier], filters.ticket) and
            contains?([ticket.title], filters.ticket_text)
      end

    own or row.checkout_id in filters.ticket_checkout_ids
  end

  defp contains?(_values, nil), do: true

  defp contains?(values, needle) do
    Enum.any?(values, &(is_binary(&1) and String.contains?(String.downcase(&1), needle)))
  end

  defp needle(text) when is_binary(text) do
    case text |> String.trim() |> String.downcase() do
      "" -> nil
      needle -> needle
    end
  end

  defp needle(_), do: nil

  defp uuid_list(ids) when is_list(ids),
    do: ids |> Enum.filter(&match?({:ok, _}, Ecto.UUID.cast(&1))) |> Enum.take(1000)

  defp uuid_list(_), do: nil

  # The session's conversation row when tmux no longer lists it, it's its
  # conversation's newest launch, and that conversation can resume.
  defp closed_row(session, actor, live, checkouts) do
    if MapSet.member?(live, session.tmux_name) do
      {nil, checkouts}
    else
      {checkout, launches} =
        checkouts[session.checkout_id] ||
          case Ash.get!(Checkout, session.checkout_id, error?: false) do
            nil -> {nil, []}
            checkout -> {checkout, launches(checkout.id, actor)}
          end

      checkouts = Map.put(checkouts, session.checkout_id, {checkout, launches})

      row =
        with %{removed_at: nil} <- checkout,
             {_, run, id, _} = launch <-
               Enum.find(newest_launches(launches), fn {s, _, _, _} -> s.id == session.id end),
             "resume" <- conversation_action(checkout, session, run, id) do
          checkout
          |> conversation_row({:agent, launch})
          |> Map.merge(%{
            checkout_id: checkout.id,
            checkout_path: checkout.path,
            tmux_name: session.tmux_name
          })
        else
          _ -> nil
        end

      {row, checkouts}
    end
  end

  # Each session's conversation as its newest launch, which is the one that
  # opens or resumes, for the sessions the actor owns.
  defp session_conversations(ids, actor) do
    owner_id = actor.id

    Session
    |> Ash.Query.filter(id in ^ids and owner_id == ^owner_id and not is_nil(checkout_id))
    |> Ash.read!()
    |> Enum.group_by(& &1.checkout_id)
    |> Enum.flat_map(fn {checkout_id, sessions} ->
      checkout = get(Checkout, checkout_id)
      launches = launches(checkout_id, actor)
      newest = Map.new(newest_launches(launches), &{conversation_key(&1), &1})

      for session <- sessions,
          launch = Enum.find(launches, fn {s, _, _, _} -> s.id == session.id end) do
        checkout
        |> conversation_row({:agent, newest[conversation_key(launch)]})
        |> Map.merge(%{for_session_id: session.id, checkout_id: checkout_id})
      end
    end)
  end

  # A Sessions table row for an ended harness session that tmux no longer lists.
  defp closed_session(row, actor) do
    %{
      key: "closed:" <> row.session_id,
      token: nil,
      name: row.tmux_name,
      socket: Runtime.socket(),
      user: to_string(actor.email),
      os_user: System.get_env("USER"),
      mine: true,
      checkout: row.checkout_path,
      command: "",
      status: "Closed",
      attached: false,
      panes: 0,
      last_activity_at: row.last_interaction_at,
      app_session: %{
        session_id: row.session_id,
        kind: "agent",
        agent: row.agent,
        checkout_id: row.checkout_id,
        name: row.name
      },
      conversation: row
    }
  end

  defp conversation_key({session, run, id, _}), do: {run.agent, id || session.id}

  # Takes launches newest first and keeps each conversation's first.
  defp newest_launches(launches), do: Enum.uniq_by(launches, &conversation_key/1)

  # Every launch in a checkout with its conversation ID, newest first.
  defp launches(checkout_id, actor) do
    owner_id = actor.id

    sessions =
      Session
      |> Ash.Query.filter(checkout_id == ^checkout_id and owner_id == ^owner_id)
      |> Ash.read!()

    ids = Enum.map(sessions, & &1.id)
    runs = index_by(ActionRun, :session_id, ids)

    events =
      Notification
      |> Ash.Query.filter(session_id in ^ids)
      |> Ash.Query.sort(session_id: :asc, occurred_at: :desc, received_at: :desc, id: :desc)
      |> Ash.Query.distinct(:session_id)
      |> Ash.read!(actor: actor)
      |> Map.new(&{&1.session_id, &1})

    sessions
    |> Enum.filter(&Map.has_key?(runs, &1.id))
    |> Enum.map(fn session ->
      run = refresh(session, runs[session.id])
      event = events[session.id]
      id = if event, do: event.provider_session_id, else: run.inputs["resume_conversation_id"]
      {session, run, id, if(event, do: event.occurred_at, else: session.inserted_at)}
    end)
    |> Enum.sort_by(
      fn {session, _, _, _} ->
        {DateTime.to_unix(session.inserted_at, :microsecond), session.id}
      end,
      :desc
    )
  end

  defp conversation_row(checkout, {:agent, {session, run, conversation, at}}) do
    snapshot(session, run)
    |> Map.take([:session_id, :name, :agent, :ticket, :status, :model, :effort, :yolo])
    |> Map.merge(%{
      kind: "agent",
      branch: run.inputs["branch"],
      last_interaction_at: at,
      conversation_action: conversation_action(checkout, session, run, conversation)
    })
  end

  defp conversation_row(_, {:shell, shell}) do
    %{
      kind: "shell",
      session_id: shell.id,
      name: shell.name,
      agent: nil,
      ticket: nil,
      status: "running",
      model: nil,
      effort: nil,
      yolo: false,
      branch: nil,
      last_interaction_at: shell.inserted_at,
      conversation_action: "open"
    }
  end

  defp conversation_action(checkout, session, run, id) do
    harness = Harnesses.get(run.agent)

    cond do
      live_conversation?(session, run) ->
        "open"

      checkout.removed_at ->
        "checkout_removed"

      run.status in ["starting", "resetting"] ->
        "starting"

      is_nil(harness) or harness.adapter not in ["codex", "claude", "antigravity"] ->
        "unsupported"

      not harness.enabled or not Harnesses.installed?(harness) ->
        "harness_unavailable"

      not match?({:ok, _}, Ecto.UUID.cast(id)) ->
        "missing_id"

      not is_binary(run.inputs["branch"]) and checkout.repository_id ->
        "unknown_branch"

      true ->
        "resume"
    end
  end

  defp live_conversation?(%{closed_at: nil} = session, run) do
    run.status != "stopped" and Runtime.alive?(session.tmux_name) and
      is_nil(Runtime.exit_code(session.tmux_name))
  end

  defp live_conversation?(_, _), do: false

  defp resume_conversation!(source, choices, actor) do
    checkout = get(Checkout, source.checkout_id)

    {session, run, id, _} =
      Enum.find(conversations(checkout.id, actor), fn {session, _, _, _} ->
        session.id == source.id
      end) || fail("stale_conversation", "Refresh the list and select the latest session.")

    case conversation_action(checkout, session, run, id) do
      "open" ->
        snapshot(session, run)

      "resume" ->
        target = {:resume, checkout.id, session.reservation_id}
        # The operator's choices, else the conversation's own model, effort and
        # YOLO mode rather than the plain profile's. An effort the harness no
        # longer offers falls back to the profile's.
        params =
          %{"harness" => run.agent, "yolo" => run.yolo, "model" => run.model}
          |> Map.merge(
            if(run.effort in Harnesses.get(run.agent).efforts,
              do: %{"effort" => run.effort},
              else: %{}
            )
          )
          |> Map.merge(choices)

        start_run(actor, target, "plain", "plain", params, fn _item, _checkout, info ->
          unless info.branch == run.inputs["branch"],
            do: fail("branch_changed", "Switch to #{run.inputs["branch"]} before resuming.")

          %{"branch" => info.branch, "resume_conversation_id" => id}
        end)

      _ ->
        fail("resume_unavailable", "This conversation cannot be resumed. Refresh the list.")
    end
  end

  # The model, effort, YOLO and fullscreen choices a launch runs with.
  defp launch_settings(actor, harness, profile_base, params) do
    settings =
      Minions.Agents.LaunchOptions.resolve(
        harness,
        Map.put(profile(profile_base, harness), :fullscreen, fullscreen(actor, harness.key)),
        params
      )

    # A harness that can't run inline always runs fullscreen.
    if Harnesses.capabilities(harness.key).inline,
      do: settings,
      else: %{settings | fullscreen: true}
  end

  # One argument as a shell would need it written.
  defp shell_word(word) do
    if Regex.match?(~r|^[A-Za-z0-9_@%+=:,./-]+$|, word),
      do: word,
      else: "'" <> String.replace(word, "'", ~S('\'')) <> "'"
  end

  defp start_run(actor, item_id, skill, profile_base, params, inputs_for) do
    harness = harness!(params)
    agent = harness.key
    configured = profile(profile_base, harness)
    settings = launch_settings(actor, harness, profile_base, params)

    additional_prompt = Minions.Agents.LaunchOptions.additional_prompt(params)
    Enum.each(["tmux", Runtime.agent_executable(agent)], &Runtime.executable!/1)
    # Prepared before the session exists so its launch ID is saved with it.
    notifications = Minions.Agents.Notifications.launch(agent)

    {session, run, cwd} =
      case transaction(fn ->
             {item, reservation, checkout} = launch_context(item_id)

             if checkout.removed_at,
               do:
                 fail(
                   "checkout_removed",
                   "Restore this checkout before starting #{harness.label}."
                 )

             if item && item.preparation == "running",
               do: fail("preparation_running", "Wait for branch preparation to finish.")

             info = Minions.LocalGit.Discovery.validate!(checkout)

             inputs =
               item
               |> inputs_for.(checkout, info)
               |> Map.put(:additional_prompt, additional_prompt)

             Minions.Workflow.Model.remember!(harness, settings.model)

             session =
               create(Session, %{
                 reservation_id: reservation && reservation.id,
                 checkout_id: checkout.id,
                 owner_id: actor.id,
                 color:
                   SessionColor.pick(Minions.Agents.CheckoutSessions.open_colors(checkout.id)),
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
             remember_profile!(profile_base, harness, configured, settings)

             {session, run, checkout.path}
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

             # Some agents start with their prompt; others have it typed once their
             # screen is ready.
             run =
               case if(run.inputs["resume_conversation_id"],
                      do: :argv,
                      else: Harnesses.adapter!(agent).prompt_delivery()
                    ) do
                 :argv ->
                   update(run, %{status: "running"})

                 {:typed, _ready?} ->
                   tap(run, fn run ->
                     :ok = Minions.Agents.Terminal.start_action(terminal, run)
                   end)
               end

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
            "Unable to launch #{harness.label}. Check tmux and #{harness.label} installation.",
          finished_at: now()
        })

        reraise error, __STACKTRACE__
    end
  end

  # Skill actions run on a ticket's reserved checkout, or on any checkout when
  # launched without one.
  defp launch_target(%{"work_item_id" => id}) when is_binary(id), do: id
  defp launch_target(%{"checkout_id" => id}) when is_binary(id), do: {:checkout, id}
  defp launch_target(_), do: fail("invalid_target", "Choose a checkout to start this action.")

  # The workspace values a skill form starts from, read from the checkout as a start would.
  defp skill_context({item, _reservation, checkout}),
    do: SkillContext.build(item, checkout, Minions.LocalGit.Discovery.validate!(checkout))

  defp launch_context({:resume, id, reservation_id}) do
    current = find(Reservation, checkout_id: id, released_at: nil)
    reservation = reservation_id && get(Reservation, reservation_id)

    if reservation && (!current || current.work_item_id != reservation.work_item_id),
      do: fail("reservation_changed", "The checkout is no longer reserved for this work item.")

    item = current && get(WorkItem, current.work_item_id)
    {item, reservation && current, get(Checkout, id)}
  end

  defp launch_context({:checkout, id}) do
    reservation = find(Reservation, checkout_id: id, released_at: nil)
    item = reservation && get(WorkItem, reservation.work_item_id)
    {item, nil, get(Checkout, id)}
  end

  defp launch_context(item_id) do
    item = get(WorkItem, item_id)

    reservation =
      find(Reservation, work_item_id: item.id, released_at: nil) ||
        fail("not_reserved", "Reserve a checkout first.")

    {item, reservation, get(Checkout, reservation.checkout_id)}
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
                "#{Harnesses.label(run.agent)} exited with an error. See its terminal output.",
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

  # An agent acts as its work item's gh identity, else its checkout's.
  defp identity_env(session) do
    reservation = session.reservation_id && get(Reservation, session.reservation_id)

    Minions.Integrations.GitHubIdentity.env(
      if reservation,
        do: get(WorkItem, reservation.work_item_id),
        else: get(Checkout, session.checkout_id)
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
      checkout_id: session.checkout_id,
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
