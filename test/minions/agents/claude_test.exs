defmodule Minions.Agents.ClaudeTest do
  use Minions.DataCase, async: false
  alias Minions.Agents.{Actions, ActionRun, Runtime, Session}
  alias Minions.Workflow.{Repository, Reservation, Store, Ticket, WorkingDirectory, WorkItem}
  alias Minions.LocalGit.{Command, Paths}

  @moduletag skip: is_nil(System.find_executable("tmux"))

  setup do
    Minions.SampleSkills.import!([Minions.SampleSkills.implement()])

    owner = Ash.Seed.seed!(Minions.Accounts.User, %{email: "claude-owner@example.test"})
    root = Path.join(System.tmp_dir!(), "minions-claude-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    root = Paths.canonical!(root)
    checkout = Path.join(root, "checkout")
    File.mkdir_p!(checkout)
    Command.git!(checkout, ["init", "-b", "main"])
    Command.git!(checkout, ["remote", "add", "origin", "https://github.com/example/claude.git"])
    Store.create(Minions.Workflow.ScanRoot, %{path: root})

    repository =
      Store.create(Repository, %{
        name: "example/claude",
        remote: "https://github.com/example/claude.git"
      })

    directory =
      Store.create(WorkingDirectory, %{
        path: checkout,
        kind: "clone",
        repository_id: repository.id
      })

    # Records its arguments one per line, then stays running like an interactive CLI.
    binary = Path.join(root, "fake-claude")
    launch = Path.join(root, "launch.txt")

    File.write!(binary, """
    #!/bin/sh
    printf '%s\\n' "$CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN" > '#{launch}.env'
    printf '%s' "$MINIONS_LAUNCH_ID" > '#{launch}.launch_id'
    printf '%s\\n' "$@" > '#{launch}'
    exec sleep 60
    """)

    File.chmod!(binary, 0o700)
    Application.put_env(:minions, :agent_executables, %{"claude" => binary})

    on_exit(fn ->
      Application.delete_env(:minions, :agent_executables)
      File.rm_rf!(root)
    end)

    %{owner: owner, directory: directory, repository: repository, root: root, launch: launch}
  end

  test "Claude starts in the checkout with its prompt and run settings", ctx do
    assert {:ok, details} = Actions.run("harness_details", %{"harness" => "claude"}, ctx.owner)
    assert details.profile == %{model: "claude-opus-5-5", effort: "medium"}
    refute details.fullscreen

    assert {:ok, run} =
             Actions.run(
               "start_harness",
               %{
                 "harness" => "claude",
                 "directory_id" => ctx.directory.id,
                 "model" => "sonnet",
                 "effort" => "max",
                 "yolo" => true,
                 "additional_prompt" => "Inspect the tests."
               },
               ctx.owner
             )

    session = Store.get(Session, run.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)

    assert run.skill == "plain"
    assert run.status == "running"

    prompt =
      Minions.Agents.LaunchOptions.append_prompt(details.prompt, "Inspect the tests.")

    assert await_launch(ctx.launch) ==
             ["--model", "sonnet", "--effort", "max", "--dangerously-skip-permissions", prompt]

    # Without it Claude draws on the alternate screen, which has no tmux history.
    assert File.read!(ctx.launch <> ".env") == "1\n"

    assert {:error, %{code: "retry_unsupported"}} =
             Actions.run("retry", %{"session_id" => session.id}, ctx.owner)

    assert Store.get(ActionRun, run.id).status == "running"
  end

  test "in fullscreen mode Claude owns the screen, and the choice is remembered", ctx do
    assert {:ok, run} =
             Actions.run(
               "start_harness",
               %{"harness" => "claude", "directory_id" => ctx.directory.id, "fullscreen" => true},
               ctx.owner
             )

    session = Store.get(Session, run.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)
    await_launch(ctx.launch)

    # Fullscreen Claude owns the mouse, so clicks reach its question options.
    assert File.read!(ctx.launch <> ".env") == "\n"
    assert Store.get(ActionRun, run.id).fullscreen

    owner = Ash.get!(Minions.Accounts.User, ctx.owner.id, authorize?: false)
    assert owner.fullscreen_harnesses == ["claude"]

    assert {:ok, %{fullscreen: true}} =
             Actions.run("harness_details", %{"harness" => "claude"}, owner)

    assert {:ok, %{fullscreen: false}} =
             Actions.run("harness_details", %{"harness" => "codex"}, owner)
  end

  test "with notifications on, Claude gets Minions-owned hooks and a launch ID", ctx do
    root = Path.join(ctx.root, "notifications")
    Application.put_env(:minions, :agent_notifications, enabled: true, root: root)
    on_exit(fn -> Application.delete_env(:minions, :agent_notifications) end)

    assert {:ok, run} =
             Actions.run(
               "start_harness",
               %{"harness" => "claude", "directory_id" => ctx.directory.id},
               ctx.owner
             )

    session = Store.get(Session, run.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)

    assert ["--model", _, "--effort", _, "--settings", settings | _] = await_launch(ctx.launch)
    assert settings == Minions.Agents.Notifications.claude_settings_path()
    assert session.launch_id
    assert File.read!(ctx.launch <> ".launch_id") == session.launch_id
  end

  test "with notifications off, Claude starts without hooks or a launch ID", ctx do
    assert {:ok, run} =
             Actions.run(
               "start_harness",
               %{"harness" => "claude", "directory_id" => ctx.directory.id},
               ctx.owner
             )

    session = Store.get(Session, run.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)

    refute "--settings" in await_launch(ctx.launch)
    refute session.launch_id
    assert File.read!(ctx.launch <> ".launch_id") == ""
  end

  test "Claude rejects efforts its CLI does not support", ctx do
    assert {:error, %{code: "invalid_effort"}} =
             Actions.run(
               "start_harness",
               %{"harness" => "claude", "directory_id" => ctx.directory.id, "effort" => "ultra"},
               ctx.owner
             )
  end

  test "skill actions run on Claude with its slash command and settings", ctx do
    {:ok, _} = Minions.Workflow.PromptSettings.save("Run approved gh commands directly.")

    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "TEST-45",
        title: "Implement"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: ctx.repository.id})
    Store.create(Reservation, %{work_item_id: item.id, directory_id: ctx.directory.id})

    # Codex settings for the same action must not leak into the Claude run.
    Minions.Agents.Profiles.save!(
      Minions.Agents.Harnesses.get!("codex"),
      "implement",
      "codex-model",
      "ultra"
    )

    Minions.Agents.Profiles.save!(
      Minions.Agents.Harnesses.get!("claude"),
      "implement",
      "sonnet",
      "high"
    )

    assert {:ok, details} =
             Actions.run(
               "skill_details",
               %{"key" => "implement", "work_item_id" => item.id, "harness" => "claude"},
               ctx.owner
             )

    assert details.profile == %{model: "sonnet", effort: "high"}

    assert {:ok, run} =
             Actions.run(
               "start_skill",
               %{"key" => "implement", "work_item_id" => item.id, "harness" => "claude"},
               ctx.owner
             )

    session = Store.get(Session, run.session_id)
    on_exit(fn -> Runtime.stop(session.tmux_name) end)

    assert %{skill: "my-skills:implement", agent: "claude", status: "running"} = run

    # The launched model is offered next time, under Claude.
    model = Store.find(Minions.Workflow.Model, name: "sonnet")
    assert model.harness_id == Minions.Agents.Harnesses.get!("claude").id
    # The prompt is only the slash command, so the skill's arguments hold nothing else.
    assert [
             "--model",
             "sonnet",
             "--effort",
             "high",
             "--append-system-prompt",
             instructions,
             prompt
           ] =
             await_launch(ctx.launch)

    assert prompt == "/my-skills:implement TEST-45"
    assert instructions == Runtime.instructions(Store.get(ActionRun, run.id))
    assert instructions =~ "Shared instructions (JSON string): "

    assert {:error, %{code: "retry_unsupported"}} =
             Actions.run("retry", %{"session_id" => session.id}, ctx.owner)

    assert {:error, %{code: "unknown_harness"}} =
             Actions.run(
               "start_skill",
               %{"key" => "implement", "work_item_id" => item.id, "harness" => "gemini"},
               ctx.owner
             )
  end

  defp await_launch(path, attempts \\ 50) do
    case File.read(path) do
      {:ok, content} when content != "" ->
        String.split(content, "\n", trim: true)

      _ when attempts > 0 ->
        Process.sleep(100)
        await_launch(path, attempts - 1)

      _ ->
        flunk("Claude was not launched")
    end
  end
end
