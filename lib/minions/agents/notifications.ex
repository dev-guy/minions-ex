defmodule Minions.Agents.Notifications do
  @moduledoc """
  The agent notification inbox's local transport. On by default in dev; elsewhere
  opt-in with `MINIONS_AGENT_NOTIFICATIONS=true`.

  A Minions-managed Codex or Claude Code launch gets an opaque launch ID and
  Minions-owned PermissionRequest, Stop, UserPromptSubmit and question (PreToolUse)
  hooks. The hook helper stages a small
  JSON envelope in a private spool directory; `drain/0` validates each envelope,
  inserts it, and only then removes it. Nothing here touches the terminal or the
  agent's approvals, and a failure here never stops an agent from starting.
  """
  require Logger
  require Ash.Query
  alias Minions.Agents.{ActionRun, Notification, Runtime, Session}

  @schema_version 1
  @envelope_keys ~w(schema_version event_id provider kind launch_id provider_session_id provider_event_key occurred_at tool_label)
  @max_envelope_bytes 16_384
  @batch 200
  @quarantine_limit 200
  @quarantine_days 7
  @abandoned_temp_seconds 600
  @hook_timeout_seconds 10
  @safe_id ~r/^[A-Za-z0-9._:-]{1,200}$/
  @safe_label ~r/^[A-Za-z0-9._:-]{1,80}$/
  @helper_name "minions-agent-hook.mjs"
  @agents %{"codex" => "codex", "claude" => "claude_code"}
  # A submitted prompt is never stored; it only closes the launch's open items.
  @prompt_submitted "prompt_submitted"
  # Codex shows a hook's statusMessage as its name in /hooks. A question mid-turn
  # fires no lifecycle hook, so PreToolUse catches each agent's question tool.
  @hook_events [
    {"PermissionRequest", "permission_request", "Minions inbox: approval requests"},
    {"Stop", "stop", "Minions inbox: finished turns"},
    {"UserPromptSubmit", "prompt_submit", "Minions inbox: new prompts"},
    {"PreToolUse", "question", "Minions inbox: questions"}
  ]
  @question_matchers %{
    "codex" => "^request_user_input(_async)?$",
    "claude_code" => "^AskUserQuestion$"
  }

  def enabled?, do: Keyword.get(config(), :enabled, false) == true

  def root, do: Keyword.get(config(), :root) || default_root()
  def spool_dir, do: Path.join(root(), "spool")
  def quarantine_dir, do: Path.join(root(), "quarantine")
  def diagnostics_file, do: Path.join(root(), "diagnostics.json")
  def helper_path, do: Path.join([root(), "bin", @helper_name])
  def launcher_path, do: Path.join([root(), "bin", "minions-agent-hook"])
  def claude_settings_path, do: Path.join([root(), "bin", "claude-settings.json"])

  defp config, do: Application.get_env(:minions, :agent_notifications, [])

  # Outside every repository and worktree, and separate per Minions checkout.
  defp default_root,
    do:
      Path.join([System.user_home!(), ".local", "state", Runtime.socket(), "agent-notifications"])

  @doc """
  Creates the private directories and installs the hook helper. Returns the
  paths a launch needs, or `{:error, code}` when hooks cannot work.
  """
  def prepare do
    node = Keyword.get_lazy(config(), :node_executable, fn -> System.find_executable("node") end)

    with :ok <- if(is_binary(node), do: :ok, else: {:error, "node_missing"}),
         :ok <- private_dir(root()),
         :ok <- Enum.reduce_while(~w(spool quarantine bin), :ok, &subdir/2),
         :ok <- install(helper_path(), helper_source()),
         :ok <- install(launcher_path(), launcher_source(node), 0o700),
         hooks = %{
           node: node,
           helper: helper_path(),
           launcher: launcher_path(),
           spool: spool_dir()
         },
         :ok <- install(claude_settings_path(), Jason.encode!(claude_settings(hooks))) do
      {:ok, hooks}
    else
      {:error, code} when is_binary(code) ->
        {:error, code}

      {:error, reason} ->
        Logger.warning("Agent notifications unavailable: #{inspect(reason)}")
        {:error, "prepare_failed"}
    end
  rescue
    error ->
      Logger.warning("Agent notifications unavailable: #{Exception.message(error)}")
      {:error, "prepare_failed"}
  end

  defp subdir(name, :ok) do
    case private_dir(Path.join(root(), name)) do
      :ok -> {:cont, :ok}
      error -> {:halt, error}
    end
  end

  # Never follows a symlink, and keeps the directory to this user.
  defp private_dir(path) do
    case File.lstat(path) do
      {:error, :enoent} -> File.mkdir_p(path)
      _ -> :ok
    end

    with {:ok, %File.Stat{type: :directory, uid: uid}} <- File.lstat(path),
         true <- uid == String.to_integer(Runtime.uid()),
         :ok <- File.chmod(path, 0o700) do
      :ok
    else
      _ -> {:error, "unsafe_directory"}
    end
  end

  defp helper_source,
    do: File.read!(Application.app_dir(:minions, ["priv", "agent_notifications", @helper_name]))

  # The hook command names this launcher, never Node.js itself. Codex remembers
  # a hook's approval by its command, so a Node.js upgrade rewrites only the
  # launcher and the approval survives. A missing Node.js exits quietly.
  defp launcher_source(node) do
    """
    #!/bin/sh
    node=#{shell_quote(node)}
    [ -x "$node" ] || exit 0
    exec "$node" #{shell_quote(helper_path())} "$@"
    """
  end

  defp install(path, content, mode \\ 0o600) do
    case File.read(path) do
      {:ok, ^content} ->
        File.chmod(path, mode)

      _ ->
        temp = path <> ".tmp-" <> Ash.UUID.generate()

        with :ok <- File.write(temp, content, [:exclusive]),
             :ok <- File.chmod(temp, mode) do
          File.rename(temp, path)
        end
    end
  end

  @doc """
  The launch ID, environment, and agent arguments for one launch, or nil when
  notifications are off or unavailable. The agent starts either way.
  """
  def launch(agent) do
    with true <- enabled?(),
         {:ok, hooks} <- prepare() do
      launch_id = Ash.UUID.generate()

      %{
        launch_id: launch_id,
        env: [{"MINIONS_LAUNCH_ID", launch_id}],
        args: agent_args(agent, hooks)
      }
    else
      _ -> nil
    end
  end

  # --settings adds to the user's and project's settings; it replaces none of their hooks.
  def agent_args("claude", _hooks), do: ["--settings", claude_settings_path()]

  # A command-line config layer; hooks.json and config.toml hooks still load.
  def agent_args("codex", hooks) do
    for {event, hook_event, name} <- @hook_events,
        arg <- [
          "-c",
          "hooks.#{event}=[{#{codex_matcher(hook_event)}hooks=[{type=\"command\",command=#{toml_string(command(hooks, "codex", hook_event))},timeout=#{@hook_timeout_seconds},statusMessage=#{toml_string(name)}}]}]"
        ],
        do: arg
  end

  defp codex_matcher("question"), do: "matcher=#{toml_string(@question_matchers["codex"])},"
  defp codex_matcher(_hook_event), do: ""

  def claude_settings(hooks) do
    hook = fn event ->
      matcher =
        if event == "question", do: %{"matcher" => @question_matchers["claude_code"]}, else: %{}

      [
        Map.put(matcher, "hooks", [
          %{
            "type" => "command",
            "command" => command(hooks, "claude_code", event),
            "timeout" => @hook_timeout_seconds
          }
        ])
      ]
    end

    %{
      "hooks" =>
        Map.new(@hook_events, fn {event, hook_event, _name} -> {event, hook.(hook_event)} end)
    }
  end

  # Hook commands run in a shell. Only Minions-owned paths and fixed words appear,
  # so the command stays the same when Node.js moves.
  defp command(hooks, provider, event),
    do: Enum.map_join([hooks.launcher, hooks.spool, provider, event], " ", &shell_quote/1)

  defp shell_quote(value), do: "'" <> String.replace(value, "'", ~S('\'')) <> "'"

  defp toml_string(value),
    do:
      ~s(") <> (value |> String.replace("\\", "\\\\") |> String.replace(~s("), ~s(\\"))) <> ~s(")

  @doc """
  Validates and ingests up to one batch of staged envelopes. A file is removed
  only after its row is committed or confirmed as a duplicate; transient
  failures stay for the next drain, and malformed files are quarantined.
  """
  def drain do
    case File.ls(spool_dir()) do
      {:ok, names} ->
        now = System.os_time(:second)
        {events, others} = Enum.split_with(names, &Regex.match?(~r/^[0-9a-f-]{36}\.json$/, &1))
        Enum.each(others, &clean_other(&1, now))

        {batch, rest} =
          events
          |> Enum.map(&{&1, mtime(Path.join(spool_dir(), &1))})
          |> Enum.sort_by(fn {name, at} -> {at || now, name} end)
          |> Enum.split(@batch)

        results =
          Enum.map(batch, fn {name, at} -> {ingest_file(Path.join(spool_dir(), name)), at} end)

        prune_quarantine()

        pending = for {{:retry, _}, at} <- results, do: at
        backlog = length(pending) + length(rest)

        %{
          inserted: Enum.count(results, &match?({{:ok, :inserted}, _}, &1)),
          duplicates: Enum.count(results, &match?({{:ok, :duplicate}, _}, &1)),
          quarantined: Enum.count(results, &match?({{:invalid, _}, _}, &1)),
          retry: length(pending),
          backlog: backlog,
          oldest_backlog:
            Enum.min(Enum.reject(pending ++ Enum.map(rest, &elem(&1, 1)), &is_nil/1), fn ->
              nil
            end)
        }

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp mtime(path) do
    case File.lstat(path, time: :posix) do
      {:ok, stat} -> stat.mtime
      _ -> nil
    end
  end

  # A helper's temporary file is finished within seconds; an old one was abandoned
  # mid-write and never became an event. Anything else does not belong here.
  defp clean_other(".tmp-" <> _ = name, now) do
    path = Path.join(spool_dir(), name)
    at = mtime(path)
    if at && now - at > @abandoned_temp_seconds, do: File.rm(path)
  end

  defp clean_other(name, _now), do: quarantine(Path.join(spool_dir(), name))

  @doc "Ingests one staged file: `{:ok, :inserted | :duplicate}`, `{:invalid, reason}`, or `{:retry, reason}`."
  def ingest_file(path) do
    case read_envelope(path) do
      {:ok, envelope} ->
        case ingest(envelope) do
          {:ok, _} = done ->
            remove(path)
            done

          {:invalid, reason} = invalid ->
            Logger.warning("Quarantined agent notification: #{reason}")
            quarantine(path)
            invalid

          retry ->
            retry
        end

      {:invalid, reason} = invalid ->
        Logger.warning("Quarantined agent notification: #{reason}")
        quarantine(path)
        invalid

      :gone ->
        {:ok, :duplicate}
    end
  end

  defp read_envelope(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular, size: size}} when size <= @max_envelope_bytes ->
        case File.read(path) do
          {:ok, body} ->
            case Jason.decode(body) do
              {:ok, map} when is_map(map) -> {:ok, map}
              _ -> {:invalid, "malformed_json"}
            end

          {:error, :enoent} ->
            :gone

          _ ->
            {:invalid, "unreadable"}
        end

      {:ok, %File.Stat{type: :regular}} ->
        {:invalid, "oversize"}

      {:ok, _} ->
        {:invalid, "not_a_file"}

      {:error, :enoent} ->
        :gone

      _ ->
        {:invalid, "unreadable"}
    end
  end

  @doc """
  Validates an envelope against its launch, inserts it once, and closes the
  launch's open items it makes stale: `{:ok, :inserted | :duplicate | :applied}`.
  """
  def ingest(envelope) do
    with {:ok, attrs} <- validate(envelope),
         {:ok, session} <- launch_session(attrs) do
      record(attrs, session)
    end
  rescue
    error ->
      Logger.warning("Agent notification ingestion failed: #{Exception.message(error)}")
      {:retry, "ingest_failed"}
  end

  def validate(%{} = envelope) do
    with :ok <-
           check(Enum.sort(Map.keys(envelope)) == Enum.sort(@envelope_keys), "unexpected_fields"),
         :ok <- check(envelope["schema_version"] == @schema_version, "unsupported_schema"),
         {:ok, event_id} <- uuid(envelope["event_id"], "invalid_event_id"),
         {:ok, launch_id} <- uuid(envelope["launch_id"], "invalid_launch_id"),
         :ok <- check(envelope["provider"] in Notification.providers(), "invalid_provider"),
         :ok <-
           check(
             envelope["kind"] in [@prompt_submitted | Notification.kinds()],
             "invalid_kind"
           ),
         :ok <- check(safe?(envelope["provider_session_id"], @safe_id), "invalid_session_id"),
         :ok <- check(optional?(envelope["provider_event_key"], @safe_id), "invalid_event_key"),
         :ok <- check(optional?(envelope["tool_label"], @safe_label), "invalid_tool_label"),
         {:ok, occurred_at, _} <- timestamp(envelope["occurred_at"]) do
      {:ok,
       %{
         schema_version: @schema_version,
         event_id: event_id,
         launch_id: launch_id,
         provider: envelope["provider"],
         kind: envelope["kind"],
         provider_session_id: envelope["provider_session_id"],
         provider_event_key: envelope["provider_event_key"],
         occurred_at: occurred_at,
         tool_label: if(envelope["kind"] == "approval_requested", do: envelope["tool_label"])
       }}
    end
  end

  def validate(_), do: {:invalid, "malformed_json"}

  defp check(true, _reason), do: :ok
  defp check(_, reason), do: {:invalid, reason}

  defp safe?(value, pattern), do: is_binary(value) and Regex.match?(pattern, value)
  defp optional?(value, pattern), do: is_nil(value) or safe?(value, pattern)

  defp uuid(value, reason) do
    case is_binary(value) && Ecto.UUID.cast(value) do
      {:ok, uuid} -> {:ok, uuid}
      _ -> {:invalid, reason}
    end
  end

  defp timestamp(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, _, _} = ok -> ok
      _ -> {:invalid, "invalid_occurred_at"}
    end
  end

  defp timestamp(_), do: {:invalid, "invalid_occurred_at"}

  # Identity comes from the Minions launch, never from paths or IDs in the event.
  defp launch_session(attrs) do
    session =
      Session
      |> Ash.Query.filter(launch_id == ^attrs.launch_id)
      |> Ash.read_one!(authorize?: false)

    run = session && Ash.read_one!(Ash.Query.filter(ActionRun, session_id == ^session.id))

    cond do
      is_nil(session) ->
        {:invalid, "unknown_launch"}

      is_nil(run) || Map.get(@agents, run.agent) != attrs.provider ->
        {:invalid, "provider_mismatch"}

      true ->
        {:ok, session}
    end
  end

  # A new prompt means the operator is back in that terminal. A finished turn
  # settles the approvals asked during it. A new approval means the turn that
  # had finished is running again.
  defp record(%{kind: @prompt_submitted} = attrs, _session) do
    supersede(attrs, Notification.kinds())
    {:ok, :applied}
  end

  defp record(attrs, session) do
    result =
      insert(
        Map.merge(attrs, %{
          session_id: session.id,
          owner_id: session.owner_id,
          received_at: DateTime.utc_now()
        })
      )

    with {:ok, _} <- result do
      supersede(
        attrs,
        if(attrs.kind == "response_finished",
          do: Notification.kinds(),
          else: ["response_finished"]
        )
      )

      result
    end
  end

  # Closes the launch's open items of these kinds that happened before this event.
  defp supersede(attrs, kinds) do
    Notification
    |> Ash.Query.filter(
      launch_id == ^attrs.launch_id and is_nil(closed_at) and kind in ^kinds and
        occurred_at < ^attrs.occurred_at and event_id != ^attrs.event_id
    )
    |> Ash.bulk_update!(:supersede, %{}, authorize?: false, strategy: [:atomic, :stream])

    :ok
  end

  defp insert(attrs) do
    case Ash.create(Notification, attrs, action: :ingest, authorize?: false) do
      {:ok, _} ->
        {:ok, :inserted}

      {:error, error} ->
        if duplicate?(attrs) do
          {:ok, :duplicate}
        else
          Logger.warning("Agent notification insert failed: #{Exception.message(error)}")
          {:retry, "insert_failed"}
        end
    end
  end

  # Confirmed by reading the committed row, not inferred from the error.
  defp duplicate?(attrs) do
    by_event = Ash.Query.filter(Notification, event_id == ^attrs.event_id)

    Ash.exists?(by_event, authorize?: false) or
      (not is_nil(attrs.provider_event_key) and
         Notification
         |> Ash.Query.filter(
           provider == ^attrs.provider and launch_id == ^attrs.launch_id and
             provider_session_id == ^attrs.provider_session_id and kind == ^attrs.kind and
             provider_event_key == ^attrs.provider_event_key
         )
         |> Ash.exists?(authorize?: false))
  end

  defp remove(path) do
    case File.rm(path) do
      :ok -> :ok
      {:error, :enoent} -> :ok
      {:error, reason} -> Logger.warning("Could not remove a staged notification: #{reason}")
    end
  end

  defp quarantine(path) do
    target = Path.join(quarantine_dir(), Path.basename(path) <> "." <> Ash.UUID.generate())

    case File.rename(path, target) do
      :ok -> :ok
      {:error, :enoent} -> :ok
      _ -> remove(path)
    end
  end

  # Bounded retention: at most @quarantine_limit files, none older than @quarantine_days.
  defp prune_quarantine do
    with {:ok, names} <- File.ls(quarantine_dir()) do
      cutoff = System.os_time(:second) - @quarantine_days * 86_400

      names
      |> Enum.map(&{Path.join(quarantine_dir(), &1), mtime(Path.join(quarantine_dir(), &1)) || 0})
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.with_index()
      |> Enum.each(fn {{path, at}, index} ->
        if index >= @quarantine_limit or at < cutoff, do: File.rm(path)
      end)
    end

    :ok
  end

  def quarantined_count do
    case File.ls(quarantine_dir()) do
      {:ok, names} -> length(names)
      _ -> 0
    end
  end

  @doc "The helper's latest error code, if it wrote one in the last five minutes."
  def recent_diagnostic do
    with {:ok, %File.Stat{type: :regular, size: size}} when size < 1024 <-
           File.lstat(diagnostics_file()),
         {:ok, body} <- File.read(diagnostics_file()),
         {:ok, %{"code" => code, "at" => at}} when is_binary(code) <- Jason.decode(body),
         {:ok, at, _} <- DateTime.from_iso8601(at),
         true <- DateTime.diff(DateTime.utc_now(), at) < 300 do
      %{code: String.slice(code, 0, 40), at: at}
    else
      _ -> nil
    end
  end
end
