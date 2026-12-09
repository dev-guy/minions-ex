defmodule Minions.Agents.NotificationsTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{ActionRun, Notification, Notifications, Session}
  alias Minions.Workflow.{Repository, Store, WorkingDirectory}

  @fixtures Path.expand("../../fixtures/agent_hooks", __DIR__)

  setup do
    root = Path.join(System.tmp_dir!(), "minions-notify-#{Ash.UUID.generate()}")
    Application.put_env(:minions, :agent_notifications, enabled: true, root: root)

    on_exit(fn ->
      Application.delete_env(:minions, :agent_notifications)
      File.rm_rf!(root)
    end)

    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "inbox-owner@example.test"})
    other = Ash.Seed.seed!(Minions.Accounts.User, %{email: "inbox-other@example.test"})

    repo =
      Store.create(Repository, %{
        name: "example/inbox",
        remote: "https://github.com/example/inbox"
      })

    directory =
      Store.create(WorkingDirectory, %{path: root, kind: "clone", repository_id: repo.id})

    codex = launch(owner, directory, "codex")
    claude = launch(owner, directory, "claude")
    antigravity = launch(owner, directory, "antigravity")

    %{
      root: root,
      owner: owner,
      other: other,
      codex: codex,
      claude: claude,
      antigravity: antigravity
    }
  end

  defp launch(owner, directory, agent) do
    session =
      Store.create(Session, %{
        owner_id: owner.id,
        directory_id: directory.id,
        tmux_name: "agent-#{Ash.UUID.generate()}",
        launch_id: Ash.UUID.generate()
      })

    Store.create(ActionRun, %{
      session_id: session.id,
      skill: "plain",
      agent: agent,
      status: "running",
      model: "test",
      effort: "medium",
      inputs: %{}
    })

    session
  end

  defp envelope(session, overrides \\ %{}) do
    Map.merge(
      %{
        "schema_version" => 1,
        "event_id" => Ash.UUID.generate(),
        "provider" => "codex",
        "kind" => "approval_requested",
        "launch_id" => session.launch_id,
        "provider_session_id" => "codex-session-1",
        "provider_event_key" => nil,
        "occurred_at" => DateTime.to_iso8601(DateTime.utc_now()),
        "tool_label" => "Bash"
      },
      overrides
    )
  end

  defp stage(envelope) do
    path = Path.join(Notifications.spool_dir(), envelope["event_id"] <> ".json")
    File.write!(path, Jason.encode!(envelope))
    path
  end

  defp rows, do: Ash.read!(Notification, authorize?: false)

  test "an envelope is stored once against its launch's session and owner", ctx do
    event = envelope(ctx.codex)
    assert {:ok, :inserted} = Notifications.ingest(event)
    assert {:ok, :duplicate} = Notifications.ingest(event)

    assert [row] = rows()
    assert row.session_id == ctx.codex.id
    assert row.owner_id == ctx.owner.id
    assert row.tool_label == "Bash"
    assert row.received_at
    refute row.seen_at
    refute row.closed_at
  end

  test "concurrent replays of one event insert one row", ctx do
    event = envelope(ctx.codex)

    results =
      1..6
      |> Enum.map(fn _ -> Task.async(fn -> Notifications.ingest(event) end) end)
      |> Enum.map(&Task.await/1)

    assert Enum.count(results, &(&1 == {:ok, :inserted})) == 1
    assert Enum.all?(results, &match?({:ok, _}, &1))
    assert length(rows()) == 1
  end

  test "separate approvals for the same tool stay separate", ctx do
    assert {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex))
    assert {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex))
    assert length(rows()) == 2
  end

  test "a repeated stop with the same turn key is one finished response", ctx do
    stop = %{"kind" => "response_finished", "provider_event_key" => "turn-7", "tool_label" => nil}
    assert {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, stop))
    assert {:ok, :duplicate} = Notifications.ingest(envelope(ctx.codex, stop))

    other_turn = Map.put(stop, "provider_event_key", "turn-8")
    assert {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, other_turn))

    other_session = Map.put(stop, "provider_session_id", "codex-subagent")
    assert {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, other_session))
    assert length(rows()) == 3
  end

  test "invalid envelopes are rejected without a row", ctx do
    for {overrides, reason} <- [
          {%{"schema_version" => 2}, "unsupported_schema"},
          {%{"provider" => "gemini"}, "invalid_provider"},
          {%{"kind" => "ticket_complete"}, "invalid_kind"},
          {%{"event_id" => "not-a-uuid"}, "invalid_event_id"},
          {%{"provider_session_id" => "../../etc"}, "invalid_session_id"},
          {%{"tool_label" => "Bash rm -rf"}, "invalid_tool_label"},
          {%{"occurred_at" => "yesterday"}, "invalid_occurred_at"},
          {%{"command" => "rm -rf /"}, "unexpected_fields"},
          {%{"launch_id" => Ash.UUID.generate()}, "unknown_launch"},
          {%{"provider" => "claude_code"}, "provider_mismatch"}
        ] do
      assert Notifications.ingest(envelope(ctx.codex, overrides)) == {:invalid, reason}
    end

    assert rows() == []
  end

  test "a finished response never keeps a tool label", ctx do
    stop = %{"kind" => "response_finished", "tool_label" => "Bash"}
    assert {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, stop))
    assert [%{tool_label: nil}] = rows()
  end

  describe "stale items" do
    defp at(seconds),
      do: DateTime.to_iso8601(DateTime.add(~U[2026-01-01 00:00:00Z], seconds))

    defp open_kinds(owner) do
      Notification
      |> Ash.read!(action: :needs_attention, actor: owner)
      |> Enum.map(&{&1.kind, &1.occurred_at.second})
    end

    defp stop(session, seconds, key),
      do:
        envelope(session, %{
          "kind" => "response_finished",
          "provider_event_key" => key,
          "tool_label" => nil,
          "occurred_at" => at(seconds)
        })

    test "a finished turn waits on the operator", ctx do
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 1, "turn-1"))
      assert open_kinds(ctx.owner) == [{"response_finished", 1}]
    end

    test "a submitted prompt closes everything earlier in that launch only", ctx do
      {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, %{"occurred_at" => at(1)}))
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 2, "turn-1"))

      {:ok, :inserted} =
        Notifications.ingest(
          envelope(ctx.claude, %{"provider" => "claude_code", "occurred_at" => at(3)})
        )

      prompt = %{"kind" => "prompt_submitted", "tool_label" => nil, "occurred_at" => at(4)}
      assert {:ok, :applied} = Notifications.ingest(envelope(ctx.codex, prompt))

      assert open_kinds(ctx.owner) == [{"approval_requested", 3}]
      assert length(rows()) == 3
    end

    test "a finished turn closes earlier approvals and finished turns", ctx do
      {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, %{"occurred_at" => at(1)}))
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 2, "turn-1"))
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 3, "turn-2"))
      assert open_kinds(ctx.owner) == [{"response_finished", 3}]
    end

    test "each session keeps only its newest open item", ctx do
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 1, "turn-1"))
      {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, %{"occurred_at" => at(2)}))
      {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, %{"occurred_at" => at(3)}))

      {:ok, :inserted} =
        Notifications.ingest(
          envelope(ctx.claude, %{"provider" => "claude_code", "occurred_at" => at(4)})
        )

      assert open_kinds(ctx.owner) == [{"approval_requested", 3}, {"approval_requested", 4}]
    end

    test "an operator's close is not overwritten", ctx do
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 1, "turn-1"))
      [row] = rows()
      Ash.update!(row, %{}, action: :close, actor: ctx.owner)
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 2, "turn-2"))
      assert "dismissed" in Enum.map(rows(), & &1.close_reason)
    end

    test "a finished turn in a closed terminal waits on no one; an approval stays", ctx do
      {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex, %{"occurred_at" => at(1)}))

      {:ok, :inserted} =
        Notifications.ingest(
          envelope(ctx.claude, %{
            "provider" => "claude_code",
            "kind" => "response_finished",
            "tool_label" => nil,
            "occurred_at" => at(2)
          })
        )

      Store.update(ctx.codex, %{closed_at: DateTime.utc_now()})
      Store.update(ctx.claude, %{closed_at: DateTime.utc_now()})
      assert open_kinds(ctx.owner) == [{"approval_requested", 1}]
    end

    test "the browser cannot supersede", ctx do
      {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex))
      [row] = rows()

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.update(row, %{}, action: :supersede, actor: ctx.owner)
    end
  end

  test "an event for a closed session is kept for the inbox", ctx do
    Store.update(ctx.codex, %{closed_at: DateTime.utc_now()})
    assert {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex))
  end

  describe "drain" do
    setup do
      {:ok, _} = Notifications.prepare()
      :ok
    end

    test "prepares private directories and the helper outside the repository", ctx do
      for dir <- [ctx.root, Notifications.spool_dir(), Notifications.quarantine_dir()] do
        assert {:ok, %File.Stat{type: :directory, mode: mode}} = File.lstat(dir)
        assert Bitwise.band(mode, 0o777) == 0o700
      end

      assert File.read!(Notifications.helper_path()) =~ "Minions agent notification hook"
      refute String.starts_with?(Notifications.root(), File.cwd!())
    end

    test "ingests staged files, then removes them", ctx do
      path = stage(envelope(ctx.codex))
      assert %{inserted: 1, backlog: 0} = Notifications.drain()
      refute File.exists?(path)
      assert length(rows()) == 1
    end

    test "duplicate spool files become one item", ctx do
      event = envelope(ctx.codex)
      first = stage(event)
      second = Path.join(Notifications.spool_dir(), Ash.UUID.generate() <> ".json")
      File.write!(second, Jason.encode!(event))

      assert %{inserted: 1, duplicates: 1} = Notifications.drain()
      refute File.exists?(first) or File.exists?(second)
      assert length(rows()) == 1
    end

    test "a crash between commit and cleanup leaves one item", ctx do
      event = envelope(ctx.codex)
      assert {:ok, :inserted} = Notifications.ingest(event)
      path = stage(event)

      assert %{duplicates: 1} = Notifications.drain()
      refute File.exists?(path)
      assert length(rows()) == 1
    end

    test "malformed and stale-launch files are quarantined", ctx do
      bad = Path.join(Notifications.spool_dir(), Ash.UUID.generate() <> ".json")
      File.write!(bad, "{not json")
      stale = stage(envelope(ctx.codex, %{"launch_id" => Ash.UUID.generate()}))
      stray = Path.join(Notifications.spool_dir(), "notes.txt")
      File.write!(stray, "x")

      assert %{quarantined: 2} = Notifications.drain()
      refute Enum.any?([bad, stale, stray], &File.exists?/1)
      assert Notifications.quarantined_count() == 3
      assert rows() == []
    end

    test "a symlink in the spool is quarantined, not followed", ctx do
      target = Path.join(ctx.root, "elsewhere.json")
      File.write!(target, Jason.encode!(envelope(ctx.codex)))
      link = Path.join(Notifications.spool_dir(), Ash.UUID.generate() <> ".json")
      File.ln_s!(target, link)

      assert %{quarantined: 1} = Notifications.drain()
      assert File.exists?(target)
      assert rows() == []
    end

    test "unfinished temporary files are left until abandoned" do
      temp = Path.join(Notifications.spool_dir(), ".tmp-" <> Ash.UUID.generate())
      File.write!(temp, "{")
      assert %{inserted: 0, backlog: 0} = Notifications.drain()
      assert File.exists?(temp)
    end
  end

  describe "hook helper" do
    @describetag skip: is_nil(System.find_executable("node"))

    setup ctx do
      {:ok, hooks} = Notifications.prepare()
      Map.put(ctx, :hooks, hooks)
    end

    defp run_hook(ctx, provider, event, fixture, env) do
      {output, status} =
        System.cmd(
          "sh",
          ["-c", ~s("$0" "$@" < "#{Path.join(@fixtures, fixture)}"), ctx.hooks.launcher] ++
            [ctx.hooks.spool, provider, event],
          env: env,
          stderr_to_stdout: true
        )

      {output, status}
    end

    defp staged do
      Notifications.spool_dir()
      |> File.ls!()
      |> Enum.reject(&String.starts_with?(&1, "."))
      |> Enum.map(&Jason.decode!(File.read!(Path.join(Notifications.spool_dir(), &1))))
    end

    test "Codex events stage only allowlisted metadata", ctx do
      env = [{"MINIONS_LAUNCH_ID", ctx.codex.launch_id}]

      assert {"", 0} =
               run_hook(ctx, "codex", "permission_request", "codex_permission_request.json", env)

      assert {"", 0} = run_hook(ctx, "codex", "stop", "codex_stop.json", env)

      files = File.ls!(Notifications.spool_dir())
      assert Enum.all?(files, &Regex.match?(~r/^[0-9a-f-]{36}\.json$/, &1))

      for file <- files do
        stat = File.lstat!(Path.join(Notifications.spool_dir(), file))
        assert Bitwise.band(stat.mode, 0o777) == 0o600
        refute File.read!(Path.join(Notifications.spool_dir(), file)) =~ "FIXTURE_SECRET"
      end

      events = Enum.sort_by(staged(), & &1["kind"])

      assert [
               %{
                 "kind" => "approval_requested",
                 "provider" => "codex",
                 "provider_session_id" => "019a5f2e-codex-session",
                 "provider_event_key" => nil,
                 "tool_label" => "Bash"
               },
               %{
                 "kind" => "response_finished",
                 "provider_event_key" => "turn-7",
                 "tool_label" => nil
               }
             ] = events

      assert %{inserted: 2} = Notifications.drain()
      assert Enum.all?(rows(), &(&1.session_id == ctx.codex.id))
    end

    test "questions stage no text; other tools stage nothing", ctx do
      codex = [{"MINIONS_LAUNCH_ID", ctx.codex.launch_id}]
      claude = [{"MINIONS_LAUNCH_ID", ctx.claude.launch_id}]

      assert {"", 0} =
               run_hook(ctx, "codex", "question", "codex_pre_tool_use_question.json", codex)

      assert {"", 0} = run_hook(ctx, "codex", "question", "codex_pre_tool_use_exec.json", codex)

      assert {"", 0} =
               run_hook(
                 ctx,
                 "claude_code",
                 "question",
                 "claude_pre_tool_use_question.json",
                 claude
               )

      for file <- File.ls!(Notifications.spool_dir()),
          do: refute(File.read!(Path.join(Notifications.spool_dir(), file)) =~ "FIXTURE_SECRET")

      assert [
               %{"kind" => "question_asked", "provider" => "claude_code", "tool_label" => nil},
               %{"kind" => "question_asked", "provider" => "codex", "tool_label" => nil}
             ] = Enum.sort_by(staged(), & &1["provider"])

      assert %{inserted: 2} = Notifications.drain()

      assert Enum.sort(Enum.map(rows(), & &1.kind)) == ["question_asked", "question_asked"]
    end

    test "a submitted prompt stages no text and closes the launch's open items", ctx do
      env = [{"MINIONS_LAUNCH_ID", ctx.codex.launch_id}]
      assert {"", 0} = run_hook(ctx, "codex", "stop", "codex_stop.json", env)
      assert %{inserted: 1} = Notifications.drain()

      assert {"", 0} =
               run_hook(ctx, "codex", "prompt_submit", "codex_user_prompt_submit.json", env)

      [file] = File.ls!(Notifications.spool_dir())
      refute File.read!(Path.join(Notifications.spool_dir(), file)) =~ "FIXTURE_SECRET"

      assert [%{"kind" => "prompt_submitted", "provider_event_key" => nil, "tool_label" => nil}] =
               staged()

      assert %{inserted: 0, quarantined: 0, backlog: 0} = Notifications.drain()
      assert [%{close_reason: "superseded", closed_at: %DateTime{}}] = rows()
    end

    test "Antigravity stages questions, idle stops and first invocations only", ctx do
      env = [{"MINIONS_LAUNCH_ID", ctx.antigravity.launch_id}]
      run = &run_hook(ctx, "antigravity", &1, &2, env)

      assert {"", 0} = run.("question", "antigravity_pre_tool_use_question.json")
      assert {"", 0} = run.("question", "antigravity_pre_tool_use_command.json")
      assert {"", 0} = run.("stop", "antigravity_stop_not_idle.json")
      assert {"", 0} = run.("prompt_submit", "antigravity_pre_invocation_later.json")
      assert {"", 0} = run.("stop", "antigravity_stop.json")

      for file <- File.ls!(Notifications.spool_dir()),
          do: refute(File.read!(Path.join(Notifications.spool_dir(), file)) =~ "FIXTURE_SECRET")

      assert [
               %{
                 "kind" => "question_asked",
                 "provider" => "antigravity",
                 "provider_session_id" => "agy-conversation-1",
                 "tool_label" => nil
               },
               %{"kind" => "response_finished", "provider_event_key" => nil}
             ] = Enum.sort_by(staged(), & &1["kind"])

      assert %{inserted: 2} = Notifications.drain()
      assert Enum.all?(rows(), &(&1.harness == "antigravity"))

      # The next prompt closes the finished turn and the question.
      assert {"", 0} = run.("prompt_submit", "antigravity_pre_invocation_first.json")
      assert [%{"kind" => "prompt_submitted"}] = staged()
      assert %{inserted: 0} = Notifications.drain()
      assert Enum.all?(rows(), &(&1.close_reason == "superseded"))
    end

    test "Antigravity hooks outside a Minions launch stage nothing and record nothing",
         ctx do
      for env <- [[], [{"MINIONS_LAUNCH_ID", ""}]] do
        assert {"", 0} =
                 run_hook(ctx, "antigravity", "stop", "antigravity_stop.json", env)
      end

      assert staged() == []
      refute File.exists?(Notifications.diagnostics_file())
    end

    test "Claude Code events stage only allowlisted metadata", ctx do
      env = [{"MINIONS_LAUNCH_ID", ctx.claude.launch_id}]

      assert {"", 0} =
               run_hook(
                 ctx,
                 "claude_code",
                 "permission_request",
                 "claude_permission_request.json",
                 env
               )

      assert {"", 0} = run_hook(ctx, "claude_code", "stop", "claude_stop.json", env)

      assert [
               %{"kind" => "approval_requested", "provider_event_key" => nil},
               %{"kind" => "response_finished", "provider_event_key" => "prompt-42"}
             ] = Enum.sort_by(staged(), & &1["kind"])

      assert %{inserted: 2} = Notifications.drain()
    end

    test "bad input, a missing launch, or a bad spool never fail the agent", ctx do
      env = [{"MINIONS_LAUNCH_ID", ctx.codex.launch_id}]
      garbage = Path.join(ctx.root, "garbage.json")
      File.write!(garbage, "not json at all")

      assert {"", 0} =
               System.cmd(
                 "sh",
                 ["-c", ~s("$0" "$@" < "#{garbage}"), ctx.hooks.launcher] ++
                   [ctx.hooks.spool, "codex", "stop"],
                 env: env
               )

      assert {"", 0} =
               run_hook(ctx, "codex", "stop", "codex_stop.json", [{"MINIONS_LAUNCH_ID", ""}])

      assert staged() == []
      # The first problem is recorded; the second falls within its rate limit.
      assert %{code: "invalid_payload"} = Notifications.recent_diagnostic()

      assert {"", 0} =
               System.cmd(
                 "sh",
                 [
                   "-c",
                   ~s("$0" "$@" < "#{Path.join(@fixtures, "codex_stop.json")}"),
                   ctx.hooks.launcher
                 ] ++
                   [Path.join(ctx.root, "missing/spool"), "codex", "stop"],
                 env: env
               )
    end
  end

  describe "launch" do
    test "is off unless enabled" do
      Application.put_env(:minions, :agent_notifications, enabled: false)
      assert Notifications.launch("codex") == nil
    end

    test "a missing Node.js starts the agent without hooks" do
      Application.put_env(:minions, :agent_notifications,
        enabled: true,
        root: Notifications.root(),
        node_executable: false
      )

      assert Notifications.launch("claude") == nil
    end

    @tag skip: is_nil(System.find_executable("node"))
    test "the hook command survives a Node.js move; the launcher follows it", ctx do
      real_node = System.find_executable("node")
      %{args: before} = Notifications.launch("codex")
      refute Enum.any?(before, &String.contains?(&1, real_node))

      launcher = File.lstat!(Notifications.launcher_path())
      assert Bitwise.band(launcher.mode, 0o777) == 0o700

      # Node.js moves, as after an nvm upgrade.
      moved = Path.join(ctx.root, "node-v99/bin/node")
      File.mkdir_p!(Path.dirname(moved))
      File.ln_s!(real_node, moved)
      config = [enabled: true, root: ctx.root, node_executable: moved]
      Application.put_env(:minions, :agent_notifications, config)

      assert %{args: ^before} = Notifications.launch("codex")
      assert File.read!(Notifications.launcher_path()) =~ moved

      claude = File.read!(Notifications.claude_settings_path())
      refute claude =~ real_node

      # Its hooks still stage events through the moved Node.js.
      {:ok, hooks} = Notifications.prepare()

      assert {"", 0} =
               System.cmd(
                 "sh",
                 [
                   "-c",
                   ~s("$0" "$@" < "#{Path.join(@fixtures, "codex_stop.json")}"),
                   hooks.launcher,
                   hooks.spool,
                   "codex",
                   "stop"
                 ],
                 env: [{"MINIONS_LAUNCH_ID", ctx.codex.launch_id}]
               )

      assert [_] = File.ls!(Notifications.spool_dir())

      # Node.js removed while agents still run: the hook exits quietly.
      File.rm!(moved)

      assert {"", 0} =
               System.cmd("sh", [
                 "-c",
                 ~s("$0" "$@" < /dev/null),
                 hooks.launcher,
                 hooks.spool,
                 "codex",
                 "stop"
               ])
    end

    @tag skip: is_nil(System.find_executable("node"))
    test "Claude gets a Minions-owned settings file; Codex gets command-line hooks" do
      assert %{launch_id: id, env: [{"MINIONS_LAUNCH_ID", id}], args: args} =
               Notifications.launch("claude")

      assert ["--settings", settings] = args
      hooks = settings |> File.read!() |> Jason.decode!() |> Map.fetch!("hooks")
      assert Map.keys(hooks) == ["PermissionRequest", "PreToolUse", "Stop", "UserPromptSubmit"]

      assert [%{"matcher" => "^AskUserQuestion$", "hooks" => [%{"command" => question}]}] =
               hooks["PreToolUse"]

      assert question =~ "'claude_code' 'question'"

      [%{"hooks" => [%{"command" => command, "type" => "command"}]}] = hooks["Stop"]
      assert command =~ "'claude_code' 'stop'"

      assert %{args: ["-c", permission, "-c", stop, "-c", prompt, "-c", question]} =
               Notifications.launch("codex")

      assert question =~
               ~r/^hooks\.PreToolUse=\[\{matcher="\^request_user_input\(_async\)\?\$",hooks=\[/

      assert question =~ "'codex' 'question'"
      assert question =~ ~s(statusMessage="Minions inbox: questions")
      assert permission =~ ~r/^hooks\.PermissionRequest=\[\{hooks=\[\{type="command",command="/
      assert permission =~ "'codex' 'permission_request'"

      assert stop =~
               "'codex' 'stop'\",timeout=10,statusMessage=\"Minions inbox: finished turns\"}]}]"

      assert permission =~ ~s(statusMessage="Minions inbox: approval requests")
      assert prompt =~ ~s(statusMessage="Minions inbox: new prompts")
      assert prompt =~ ~r/^hooks\.UserPromptSubmit=.*'codex' 'prompt_submit'/
    end
  end

  describe "inbox actions" do
    setup ctx do
      {:ok, :inserted} = Notifications.ingest(envelope(ctx.codex))
      [row] = rows()
      Map.put(ctx, :row, row)
    end

    test "reading an item keeps it in needs attention; closing moves it to history", ctx do
      seen = Ash.update!(ctx.row, %{}, action: :mark_seen, actor: ctx.owner)
      assert seen.seen_at
      refute seen.closed_at

      assert [_] = Ash.read!(Notification, action: :needs_attention, actor: ctx.owner)
      assert [] = Ash.read!(Notification, action: :history, actor: ctx.owner)

      closed = Ash.update!(seen, %{}, action: :close, actor: ctx.owner)
      assert closed.close_reason == "dismissed"
      assert closed.seen_at == seen.seen_at

      assert [] = Ash.read!(Notification, action: :needs_attention, actor: ctx.owner)
      assert [%{id: id}] = Ash.read!(Notification, action: :history, actor: ctx.owner)
      assert id == closed.id

      again = Ash.update!(closed, %{}, action: :close, actor: ctx.owner)
      assert again.closed_at == closed.closed_at
    end

    test "the inbox belongs to its owner", ctx do
      assert [] = Ash.read!(Notification, action: :needs_attention, actor: ctx.other)

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.update(ctx.row, %{}, action: :close, actor: ctx.other)

      assert {:error, _} = Ash.create(Notification, %{}, action: :ingest, actor: ctx.owner)

      Ash.update!(ctx.row, %{}, action: :close, actor: ctx.owner)
      assert [] = Ash.read!(Notification, action: :history, actor: ctx.other)

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.update(ctx.row, %{}, action: :mark_unread, actor: ctx.other)
    end

    test "an open item can be marked unread; a closed one cannot", ctx do
      seen = Ash.update!(ctx.row, %{}, action: :mark_seen, actor: ctx.owner)
      unread = Ash.update!(seen, %{}, action: :mark_unread, actor: ctx.owner)
      refute unread.seen_at
      refute unread.closed_at

      closed = Ash.update!(unread, %{}, action: :close, actor: ctx.owner)

      assert {:error, %Ash.Error.Invalid{}} =
               Ash.update(closed, %{}, action: :mark_unread, actor: ctx.owner)
    end

    test "history lists the newest event first, pages, and includes items the agent moved past",
         ctx do
      Ash.update!(ctx.row, %{}, action: :close, actor: ctx.owner)

      later =
        for n <- 1..2 do
          {:ok, :inserted} =
            Notifications.ingest(
              envelope(ctx.codex, %{"event_id" => Ash.UUID.generate(), "occurred_at" => at(n)})
            )

          row = Enum.find(rows(), &is_nil(&1.closed_at))
          Ash.update!(row, %{}, action: :close, actor: ctx.owner)
        end

      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 5, "turn-1"))
      {:ok, :inserted} = Notifications.ingest(stop(ctx.codex, 6, "turn-2"))
      superseded = Enum.find(rows(), &(&1.close_reason == "superseded"))

      page =
        Ash.read!(Notification,
          action: :history,
          actor: ctx.owner,
          page: [limit: 2, offset: 0, count: true]
        )

      assert page.count == 4
      assert page.more?
      [older, newer] = Enum.map(later, & &1.id)
      # ctx.row happened now; the others at fixed earlier times.
      assert Enum.map(page.results, & &1.id) == [ctx.row.id, superseded.id]

      next =
        Ash.read!(Notification,
          action: :history,
          actor: ctx.owner,
          page: [limit: 2, offset: 2]
        )

      assert Enum.map(next.results, & &1.id) == [newer, older]
    end

    test "needs attention is oldest first with a stable tie-break", ctx do
      at = DateTime.to_iso8601(~U[2026-01-01 00:00:00Z])
      ids = for _ <- 1..3, do: Ash.UUID.generate()

      for id <- Enum.shuffle(ids),
          do:
            {:ok, :inserted} =
              Notifications.ingest(envelope(ctx.codex, %{"event_id" => id, "occurred_at" => at}))

      listed = Ash.read!(Notification, action: :needs_attention, actor: ctx.owner)
      assert Enum.map(listed, & &1.event_id) == Enum.sort(ids) ++ [ctx.row.event_id]
    end
  end
end
