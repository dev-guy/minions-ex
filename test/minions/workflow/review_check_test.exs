defmodule Minions.Workflow.ReviewCheckTest do
  use Minions.DataCase, async: false

  alias Minions.Workflow.{
    AgentSettings,
    Actions,
    PullRequest,
    Repository,
    Reservation,
    ReviewCheck,
    Ticket,
    WorkingDirectory,
    WorkItem
  }

  alias Minions.Workflow.Store

  @url "https://github.com/example/app/pull/5235"

  defp report, do: ReviewCheck.report(@url)

  alias Minions.Integrations.ReviewCheckWorker

  # Answers the evidence collector's gh reads for @url: no reviews, comments or commits.
  defp stub_evidence do
    Application.put_env(:minions, :pr_evidence_command, fn "gh", args, _opts ->
      endpoint = args |> Enum.at(3) |> String.downcase()

      case endpoint do
        "user" ->
          {Jason.encode!(%{login: "me"}), 0}

        "repos/example/app/pulls/5235" ->
          {Jason.encode!(%{
             number: 5235,
             html_url: "https://github.com/Example/App/pull/5235",
             head: %{sha: "abc", ref: "PROJ-869"},
             user: %{login: "author"},
             commits: 0
           }), 0}

        _paginated ->
          {"[[]]", 0}
      end
    end)

    on_exit(fn -> Application.delete_env(:minions, :pr_evidence_command) end)
  end

  setup do
    Minions.SampleSkills.import!([
      Minions.SampleSkills.bot_review(),
      Minions.SampleSkills.implement()
    ])

    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-869",
        title: "Recovery"
      })

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id})

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/review-check",
        kind: "clone",
        repository_id: repo.id,
        branch: "PROJ-869",
        pr_number: 5235,
        pr_url: "https://github.com/example/app/pull/5235"
      })

    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    Store.create(PullRequest, %{
      work_item_id: item.id,
      number: 5235,
      url: "https://github.com/example/app/pull/5235",
      state: "OPEN",
      head: "PROJ-869",
      head_sha: "abc"
    })

    stub_health(false, ["CI / test", "Lint"])
    on_exit(fn -> Application.delete_env(:minions, :pr_health_command) end)

    stub_evidence()
    owner = self()

    Application.put_env(:minions, :review_check_command, fn exe, args, opts ->
      case exe do
        "codex" ->
          schema =
            args |> Enum.find_index(&(&1 == "--output-schema")) |> then(&Enum.at(args, &1 + 1))

          send(owner, {:codex, args, Jason.decode!(File.read!(schema)), opts})

          {Jason.encode!(%{
             actionable: true,
             reviewers: ["bob-example", "coderabbitai[bot]"],
             text: "Unaccounted for: 1\nBob: reply to the recovery finding."
           }), 0}
      end
    end)

    on_exit(fn -> Application.delete_env(:minions, :review_check_command) end)
    %{item: item, directory: directory}
  end

  test "Claude runs the check when configured, with its own model and read-only tools", %{
    item: item
  } do
    assert {:ok, _} = Actions.run(:set_review_check_harness, %{harness: "claude"})

    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               harness: "claude",
               profile: "review_check",
               model: "claude-test-model",
               effort: "high"
             })

    previous = Application.get_env(:minions, :review_check_command)
    owner = self()

    Application.put_env(:minions, :review_check_command, fn
      "claude", args, opts ->
        send(owner, {:claude, args, opts})

        {Jason.encode!(%{
           type: "result",
           structured_output: %{actionable: false, text: "Nothing outstanding.", reviewers: []}
         }), 0}

      "codex", _, _ ->
        flunk("Codex must not run when Claude is configured")

      exe, args, opts ->
        previous.(exe, args, opts)
    end)

    assert {:ok, %{already_running: false}} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert job.args["agent"] == "claude"
    assert job.args["model"] == "claude-test-model"
    assert job.args["effort"] == "high"

    assert :ok = ReviewCheckWorker.perform(job)
    assert_received {:claude, args, opts}
    assert ["-p", _prompt] = Enum.take(args, -2)
    assert Enum.at(args, Enum.find_index(args, &(&1 == "--model")) + 1) == "claude-test-model"
    assert Enum.at(args, Enum.find_index(args, &(&1 == "--tools")) + 1) == "Read"
    refute "--dangerously-skip-permissions" in args
    schema = Enum.at(args, Enum.find_index(args, &(&1 == "--json-schema")) + 1)
    assert %{"required" => ["actionable", "text", "reviewers"]} = Jason.decode!(schema)
    assert opts[:cd]

    updated = report()
    assert updated.review_check_status == "complete"
    assert updated.review_check_text == "Nothing outstanding."
    assert updated.review_check_actionable == false

    # Claude has no "ultra" effort.
    Store.update(
      Store.find(AgentSettings,
        harness_id: Minions.Agents.Harnesses.get!("claude").id,
        profile: "review_check"
      ),
      %{effort: "ultra"}
    )

    assert {:error, %{code: "invalid_effort"}} = ReviewCheck.enqueue(item.id)
  end

  test "Antigravity runs the check when chosen, with its saved model, read-only", %{item: item} do
    assert {:ok, _} = Actions.run(:set_review_check_harness, %{harness: "antigravity"})

    # It has no default model, so a check needs one saved first.
    assert {:error, %{code: "invalid_model", detail: detail}} = ReviewCheck.enqueue(item.id)
    assert detail =~ "Antigravity's Pull Request Assessment in Settings → Models"

    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               harness: "antigravity",
               profile: "review_check",
               model: "gemini-test",
               effort: "medium"
             })

    previous = Application.get_env(:minions, :review_check_command)
    owner = self()

    Application.put_env(:minions, :review_check_command, fn
      "agy", args, opts ->
        send(owner, {:agy, args, opts})

        {Jason.encode!(%{
           status: "SUCCESS",
           structured_output: %{actionable: false, text: "Nothing outstanding.", reviewers: []}
         }), 0}

      exe, args, opts ->
        previous.(exe, args, opts)
    end)

    assert {:ok, %{already_running: false}} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert job.args["agent"] == "antigravity"
    assert :ok = ReviewCheckWorker.perform(job)

    assert_received {:agy, args, opts}
    assert Enum.at(args, Enum.find_index(args, &(&1 == "--model")) + 1) == "gemini-test"
    assert Enum.at(args, Enum.find_index(args, &(&1 == "--effort")) + 1) == "medium"
    assert Enum.at(args, Enum.find_index(args, &(&1 == "--mode")) + 1) == "plan"
    assert opts[:cd]

    updated = report()
    assert updated.review_check_status == "complete"
    assert updated.review_check_text == "Nothing outstanding."
  end

  test "review check pins explicit launch overrides and applies YOLO only when selected", %{
    item: item
  } do
    {:ok, _} = Minions.Workflow.PromptSettings.save("Run approved gh commands directly.")

    assert {:ok, _} =
             ReviewCheck.enqueue(item.id, %{
               "model" => "override-model",
               "effort" => "high",
               "yolo" => true,
               "additional_prompt" => "Focus on stale approvals.\nInclude replies."
             })

    [job] = Repo.all(Oban.Job)
    assert job.args["model"] == "override-model"
    assert job.args["effort"] == "high"
    assert job.args["yolo"]
    assert job.args["additional_prompt"] == "Focus on stale approvals.\nInclude replies."
    assert :ok = ReviewCheckWorker.perform(job)
    assert_receive {:codex, args, _, _}
    assert "--dangerously-bypass-approvals-and-sandbox" in args
    refute "--sandbox" in args
    refute List.last(args) =~ Minions.Agents.LaunchOptions.guidance()

    [_, encoded] =
      String.split(List.last(args), " Additional instructions (JSON string): ", parts: 2)

    assert Jason.decode!(encoded) == job.args["additional_prompt"]
  end

  test "check is queued per work item, defaults are pinned, duplicate requests reuse it", %{
    item: item
  } do
    assert {:ok, %{already_running: false}} = ReviewCheck.enqueue(item.id)
    assert {:ok, %{already_running: true}} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert job.args["model"] == "gpt-5.6-sol"
    assert job.args["effort"] == "medium"
    assert job.args["pr_url"] == "https://github.com/example/app/pull/5235"
    assert :ok = ReviewCheckWorker.perform(job)
    updated = report()
    assert updated.review_check_status == "complete"
    assert updated.review_check_text =~ "Bob"
    assert updated.review_check_login == "me"
    assert updated.review_check_head_sha == "abc"
    assert updated.url == String.downcase(job.args["pr_url"])
    assert Store.get(WorkItem, item.id).status == item.status
    assert_receive {:codex, args, schema, opts}
    assert "read-only" in args
    assert "--ignore-user-config" in args
    assert "gpt-5.6-sol" in args
    assert ~s(model_reasoning_effort="medium") in args
    assert "--output-schema" in args

    assert schema["required"] == ["actionable", "text", "reviewers"]
    assert opts[:stderr_to_stdout] == true
    assert updated.review_check_actionable == true
    assert updated.review_check_has_merge_conflicts == true
    assert updated.review_check_checks_passed == false
    assert updated.review_check_failed_checks == ["CI / test", "Lint"]
    assert updated.review_check_reviewers == ["bob-example", "coderabbitai[bot]"]
  end

  test "gh status overrides a clean Codex review report", %{item: item} do
    runner = Application.fetch_env!(:minions, :review_check_command)

    Application.put_env(:minions, :review_check_command, fn
      "codex", _, _ ->
        {Jason.encode!(%{
           actionable: false,
           text: "All feedback accounted for.",
           reviewers: []
         }), 0}

      exe, args, opts ->
        runner.(exe, args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert :ok = ReviewCheckWorker.perform(job)
    assert report().review_check_actionable == false
    assert report().review_check_reviewers == []
    assert report().review_check_checks_passed == false
    assert report().review_check_failed_checks == ["CI / test", "Lint"]
  end

  test "only Codex-confirmed reviewers are stored, deduplicated case insensitively", %{item: item} do
    runner = Application.fetch_env!(:minions, :review_check_command)

    Store.create(Minions.Workflow.ReviewCycle, %{
      work_item_id: item.id,
      sequence: 1,
      expected_reviewers: ["requested-only"]
    })

    Application.put_env(:minions, :review_check_command, fn
      "codex", _, _ ->
        {Jason.encode!(%{
           actionable: false,
           text: "Accounted for.",
           reviewers: ["Dana-Example", "coderabbitai[bot]", "dana-example", "bob-example"]
         }), 0}

      exe, args, opts ->
        runner.(exe, args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert :ok = ReviewCheckWorker.perform(job)
    updated = report()

    assert updated.review_check_reviewers == [
             "bob-example",
             "coderabbitai[bot]",
             "Dana-Example"
           ]

    refute "requested-only" in updated.review_check_reviewers
  end

  test "merge conflicts preserve true, false and unknown independently of review follow-up", %{
    item: item
  } do
    runner = Application.fetch_env!(:minions, :review_check_command)

    for conflicts <- [true, false, nil] do
      stub_health(if(is_nil(conflicts), do: nil, else: !conflicts), [])

      Application.put_env(:minions, :review_check_command, fn
        "codex", _, _ ->
          {Jason.encode!(%{actionable: false, text: "Feedback accounted for.", reviewers: []}), 0}

        exe, args, opts ->
          runner.(exe, args, opts)
      end)

      assert {:ok, _} = ReviewCheck.enqueue(item.id)
      current = report()

      job =
        Repo.one!(
          from j in Oban.Job,
            where: fragment("?->>'token'", j.args) == ^current.review_check_token
        )

      assert :ok = ReviewCheckWorker.perform(job)
      updated = report()
      assert updated.review_check_has_merge_conflicts == conflicts
      refute updated.review_check_actionable
    end
  end

  test "failed checks are independent of feedback and a new check clears previous failures", %{
    item: item
  } do
    runner = Application.fetch_env!(:minions, :review_check_command)

    for {checks_passed, failed_checks} <- [
          {false, ["CI / test", "Lint", "CI / test"]},
          {true, []}
        ] do
      stub_health(true, failed_checks)

      Application.put_env(:minions, :review_check_command, fn
        "codex", _, _ ->
          {Jason.encode!(%{actionable: false, text: "Feedback accounted for.", reviewers: []}), 0}

        exe, args, opts ->
          runner.(exe, args, opts)
      end)

      assert {:ok, _} = ReviewCheck.enqueue(item.id)
      current = report()

      job =
        Repo.one!(
          from j in Oban.Job,
            where: fragment("?->>'token'", j.args) == ^current.review_check_token
        )

      assert :ok = ReviewCheckWorker.perform(job)
      updated = report()
      assert updated.review_check_checks_passed == checks_passed
      assert updated.review_check_failed_checks == Enum.uniq(failed_checks)
      refute updated.review_check_actionable
    end
  end

  test "a failed health fetch preserves the previous result without invoking Codex", %{item: item} do
    Store.update(ReviewCheck.report!(@url), %{
      review_check_has_merge_conflicts: true,
      review_check_checks_passed: false
    })

    Application.put_env(:minions, :pr_health_command, fn _, _, _ -> {"unavailable", 1} end)
    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert {:error, _} = ReviewCheckWorker.perform(job)
    updated = report()
    assert updated.review_check_has_merge_conflicts == true
    assert updated.review_check_checks_passed == false
    assert updated.review_check_error =~ "Could not refresh PR checks"
    refute_received {:codex, _, _, _}
  end

  test "different review and health heads cannot produce a report", %{item: item} do
    stub_health(true, [], "new-head")
    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert {:error, _} = ReviewCheckWorker.perform(job)
    assert report().review_check_error =~ "PR head changed"
    refute_received {:codex, _, _, _}
  end

  test "invalid JSON cannot replace a previous report or turn its indicator green", %{item: item} do
    runner = Application.fetch_env!(:minions, :review_check_command)
    test_pid = self()

    Store.update(ReviewCheck.report!(@url), %{
      review_check_text: "Previous actionable report",
      review_check_reviewers: ["prior-reviewer"],
      review_check_has_merge_conflicts: true,
      review_check_checks_passed: false,
      review_check_failed_checks: ["CI / test"],
      review_check_actionable: true
    })

    for output <- [
          "not json",
          ~s({"actionable":"false","text":"report","reviewers":[]}),
          ~s({"actionable":false,"text":"","reviewers":[]}),
          ~s({"actionable":false,"reviewers":[]}),
          ~s({"actionable":false,"text":"report","extra":1,"reviewers":[]}),
          ~s({"actionable":false,"text":"report"}),
          ~s({"actionable":false,"text":"report","reviewers":"bob"}),
          ~s({"actionable":false,"text":"report","reviewers":[123]}),
          ~s({"actionable":false,"text":"report","reviewers":["not a login"]})
        ] do
      Application.put_env(:minions, :review_check_command, fn
        "codex", _, _ ->
          send(test_pid, :invalid_attempt)
          {output, 0}

        exe, args, opts ->
          runner.(exe, args, opts)
      end)

      assert {:ok, _} = ReviewCheck.enqueue(item.id)
      current = report()

      job =
        Repo.one!(
          from j in Oban.Job,
            where: fragment("?->>'token'", j.args) == ^current.review_check_token
        )

      assert {:error, _} = ReviewCheckWorker.perform(job)
      assert_received :invalid_attempt
      assert_received :invalid_attempt
      assert_received :invalid_attempt
      refute_received :invalid_attempt
      updated = report()
      assert updated.review_check_status == "failed"
      assert updated.review_check_output =~ output
      assert updated.review_check_text == "Previous actionable report"
      assert updated.review_check_reviewers == ["prior-reviewer"]
      assert updated.review_check_has_merge_conflicts == true
      assert updated.review_check_checks_passed == false
      assert updated.review_check_failed_checks == ["CI / test"]
      assert updated.review_check_actionable == true
    end
  end

  test "invalid output retries against the same snapshot and can recover", %{item: item} do
    counter = start_supervised!({Agent, fn -> 0 end})
    runner = Application.fetch_env!(:minions, :review_check_command)
    test_pid = self()

    Application.put_env(:minions, :review_check_command, fn
      "codex", _, opts ->
        send(test_pid, {:attempt_timeout, opts[:timeout]})

        case Agent.get_and_update(counter, &{&1, &1 + 1}) do
          0 ->
            {"invalid json", 0}

          _ ->
            {Jason.encode!(%{
               actionable: false,
               text: "All feedback accounted for.",
               reviewers: []
             }), 0}
        end

      exe, args, opts ->
        runner.(exe, args, opts)
    end)

    # Evidence is collected once, starting with gh's signed-in user.
    gh = Application.fetch_env!(:minions, :pr_evidence_command)

    Application.put_env(:minions, :pr_evidence_command, fn "gh", args, opts ->
      if Enum.at(args, 3) == "user", do: send(test_pid, :collected)
      gh.("gh", args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert :ok = ReviewCheckWorker.perform(job)
    assert Agent.get(counter, & &1) == 2
    assert_received :collected
    refute_received :collected
    assert_received {:attempt_timeout, first_timeout}
    assert_received {:attempt_timeout, second_timeout}
    assert second_timeout <= first_timeout
    assert first_timeout <= 480_000
    updated = report()
    assert updated.review_check_status == "complete"
    assert updated.review_check_actionable == false
  end

  test "a Codex tool failure is reported without retrying", %{item: item} do
    runner = Application.fetch_env!(:minions, :review_check_command)
    test_pid = self()

    Application.put_env(:minions, :review_check_command, fn
      "codex", _, _ ->
        send(test_pid, :tool_attempt)
        {"authentication failed", 1}

      exe, args, opts ->
        runner.(exe, args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert {:error, _} = ReviewCheckWorker.perform(job)
    assert_received :tool_attempt
    refute_received :tool_attempt
    assert report().review_check_error =~ "codex failed"
    assert report().review_check_output == "authentication failed"
  end

  test "Codex progress is captured separately from its structured final message", %{item: item} do
    runner = Application.fetch_env!(:minions, :review_check_command)

    Application.put_env(:minions, :review_check_command, fn
      "codex", args, opts ->
        message_path =
          args
          |> Enum.find_index(&(&1 == "--output-last-message"))
          |> then(&Enum.at(args, &1 + 1))

        script = ~S"""
        IO.puts(:stderr, "Codex progress on stderr")
        File.write!(hd(System.argv()), ~s({"actionable":false,"text":"Clean report","reviewers":[]}))
        """

        Minions.LocalGit.Command.run("elixir", ["-e", script, message_path], opts)

      exe, args, opts ->
        runner.(exe, args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert :ok = ReviewCheckWorker.perform(job)
    assert report().review_check_text == "Clean report"
  end

  test "Codex failures retain stdout and stderr for the output viewer", %{item: item} do
    runner = Application.fetch_env!(:minions, :review_check_command)

    Application.put_env(:minions, :review_check_command, fn
      "codex", _, opts ->
        Minions.LocalGit.Command.run(
          "elixir",
          [
            "-e",
            ~S|IO.puts("stdout detail"); IO.puts(:stderr, "schema rejected"); System.halt(1)|
          ],
          opts
        )

      exe, args, opts ->
        runner.(exe, args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert {:error, _} = ReviewCheckWorker.perform(job)
    updated = report()
    assert updated.review_check_output =~ "stdout detail"
    assert updated.review_check_output =~ "schema rejected"
    assert updated.review_check_error =~ "exit 1"

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    assert report().review_check_output == nil
  end

  test "timeouts preserve output captured before the deadline", %{item: item} do
    runner = Application.fetch_env!(:minions, :review_check_command)

    Application.put_env(:minions, :review_check_command, fn
      "codex", _, opts ->
        File.write!(opts[:output_path], "Partial Codex output before timeout")
        Store.fail("command_timeout", "Codex timed out")

      exe, args, opts ->
        runner.(exe, args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert {:error, _} = ReviewCheckWorker.perform(job)

    assert report().review_check_output ==
             "Partial Codex output before timeout"
  end

  test "settings persist and a queued job retains its selected settings", %{item: item} do
    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               harness: "codex",
               profile: "review_check",
               model: "gpt-6.1-sol",
               effort: "high"
             })

    assert {:ok, _} = ReviewCheck.enqueue(item.id)

    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               harness: "codex",
               profile: "review_check",
               model: "gpt-5.6-sol",
               effort: "medium"
             })

    [job] = Repo.all(Oban.Job)
    assert job.args["model"] == "gpt-6.1-sol"
    assert job.args["effort"] == "high"

    assert Store.find(AgentSettings,
             harness_id: Minions.Agents.Harnesses.get!("codex").id,
             profile: "review_check"
           ).model == "gpt-5.6-sol"

    assert {:error, _} =
             Actions.run(:configure_review_agent, %{
               harness: "codex",
               profile: "review_check",
               model: "bad model --flag",
               effort: "medium"
             })

    assert {:error, _} =
             Actions.run(:configure_review_agent, %{
               harness: "codex",
               profile: "review_check",
               model: "gpt-5.6-sol",
               effort: "wrong"
             })
  end

  test "the Claude profile saves a model and rejects ultra effort" do
    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               harness: "claude",
               profile: "plain",
               model: "sonnet",
               effort: "max"
             })

    assert %{model: "sonnet", effort: "max"} =
             Store.find(AgentSettings,
               harness_id: Minions.Agents.Harnesses.get!("claude").id,
               profile: "plain"
             )

    assert {:error, _} =
             Actions.run(:configure_review_agent, %{
               harness: "claude",
               profile: "plain",
               model: "opus",
               effort: "ultra"
             })

    assert Store.find(AgentSettings,
             harness_id: Minions.Agents.Harnesses.get!("claude").id,
             profile: "plain"
           ).model == "sonnet"
  end

  test "Claude skill actions keep settings separate from Codex" do
    assert {:ok, _} =
             Actions.run(:configure_review_agent, %{
               harness: "claude",
               profile: "bot_review",
               model: "opus",
               effort: "xhigh"
             })

    assert %{model: "opus", effort: "xhigh"} =
             Store.find(AgentSettings,
               harness_id: Minions.Agents.Harnesses.get!("claude").id,
               profile: "bot_review"
             )

    assert is_nil(
             Store.find(AgentSettings,
               harness_id: Minions.Agents.Harnesses.get!("codex").id,
               profile: "bot_review"
             )
           )

    assert {:error, _} =
             Actions.run(:configure_review_agent, %{
               harness: "claude",
               profile: "implement",
               model: "opus",
               effort: "ultra"
             })
  end

  test "failed check keeps the previous text and records an error", %{item: item} do
    Store.update(ReviewCheck.report!(@url), %{
      review_check_text: "Previous report",
      review_check_login: "me"
    })

    Application.put_env(:minions, :review_check_command, fn _, _, _ -> {"failure", 1} end)
    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert {:error, _} = ReviewCheckWorker.perform(job)
    updated = report()
    assert updated.review_check_status == "failed"
    assert updated.review_check_text == "Previous report"
    assert updated.review_check_error =~ "codex failed"
  end

  test "a completed review preserves a newer automatic GitHub health snapshot", %{item: item} do
    # Newer than the evidence the check is about to collect.
    checked_at = DateTime.add(DateTime.utc_now(), 60)

    Store.update(ReviewCheck.report!(@url), %{
      pr_health_checked_at: checked_at,
      pr_health_head_sha: "new-head",
      review_check_has_merge_conflicts: false,
      review_check_checks_passed: true,
      review_check_failed_checks: []
    })

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert :ok = ReviewCheckWorker.perform(job)
    updated = report()
    assert updated.review_check_status == "complete"
    assert updated.review_check_text =~ "Bob"
    assert updated.pr_health_checked_at == checked_at
    assert updated.pr_health_head_sha == "new-head"
    assert updated.review_check_has_merge_conflicts == false
    assert updated.review_check_checks_passed == true
    assert updated.review_check_failed_checks == []
  end

  test "checks assess with the Pull Request Assessment prompt, pinned when queued", %{
    item: item
  } do
    # The migration seeds the built-in prompt; no skill is installed or chosen.
    assert Minions.Workflow.PromptSettings.pr_assessment() =~ "Accounting rules"
    assert {:ok, _} = Minions.Workflow.PromptSettings.save_pr_assessment("Judge carefully.")

    # The agent receives the prompt through a file; capture it while the check runs.
    previous = Application.fetch_env!(:minions, :review_check_command)
    owner = self()

    Application.put_env(:minions, :review_check_command, fn
      "codex", args, opts ->
        [path] =
          Regex.run(~r{"([^"]*instructions\.md)"}, List.last(args), capture: :all_but_first)

        send(owner, {:instructions, File.read!(path)})
        previous.("codex", args, opts)

      exe, args, opts ->
        previous.(exe, args, opts)
    end)

    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    assert job.args["instructions"] == "Judge carefully."
    refute Map.has_key?(job.args, "skill")

    # Editing the prompt after queueing doesn't change the queued check.
    assert {:ok, _} = Minions.Workflow.PromptSettings.save_pr_assessment("Something else.")
    assert :ok = ReviewCheckWorker.perform(job)
    assert_received {:instructions, "Judge carefully."}

    # Restoring the default brings back the built-in text.
    default = Minions.Workflow.PromptSettings.pr_assessment_default()
    assert default =~ "## Result fields"
    assert {:ok, _} = Minions.Workflow.PromptSettings.save_pr_assessment(default)
    assert Minions.Workflow.PromptSettings.pr_assessment() =~ "## Result fields"
  end

  test "an empty Pull Request Assessment prompt can't be saved" do
    assert {:error, _} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:update_pr_assessment_prompt, %{prompt: "   "})
             |> Ash.run_action()
  end

  test "a directory's PR can be checked without a work item or Linear ticket", %{
    directory: directory,
    item: item
  } do
    Ash.destroy!(Store.find(Reservation, directory_id: directory.id))

    assert {:ok, %{already_running: false}} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:check_pr_reviews, %{directory_id: directory.id},
               actor: Ash.Seed.seed!(Minions.Accounts.User, %{email: "check@example.test"})
             )
             |> Ash.run_action()

    [job] = Repo.all(Oban.Job)
    assert job.args["subject"] == "directory"
    assert job.args["subject_id"] == directory.id
    assert :ok = ReviewCheckWorker.perform(job)
    assert report().review_check_status == "complete"
    assert report().review_check_text =~ "Bob"

    # A work item showing the same PR shares its report, so it sees the running check.
    assert {:ok, %{already_running: false}} = ReviewCheck.enqueue({:directory, directory.id})
    assert {:ok, %{already_running: true}} = ReviewCheck.enqueue(item.id)
  end

  test "a PR change during a check cannot attach the report to the new PR", %{item: item} do
    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)

    Store.update(Store.find(PullRequest, work_item_id: item.id), %{
      number: 999,
      url: "https://github.com/example/app/pull/999"
    })

    assert {:error, _} = ReviewCheckWorker.perform(job)
    updated = report()
    assert updated.review_check_status == "failed"
    assert updated.review_check_error =~ "PR or its branch changed"
    assert updated.review_check_text == nil
  end

  test "missing PR and unauthenticated requests are rejected", %{item: item} do
    Ash.destroy!(Store.find(PullRequest, work_item_id: item.id))
    assert {:error, %{code: "no_pr"}} = ReviewCheck.enqueue(item.id)
    assert Repo.all(Oban.Job) == []

    assert {:error, _} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(:check_pr_reviews, %{work_item_id: item.id})
             |> Ash.run_action()
  end

  test "the work item's linked PR is checked, not its directory's", %{
    item: item,
    directory: directory
  } do
    # The reserved directory moved on to another branch and its PR.
    Store.update(directory, %{
      branch: "PROJ-1132",
      pr_number: 5402,
      pr_url: "https://github.com/example/app/pull/5402"
    })

    assert ReviewCheck.target(item) == %{
             url: "https://github.com/example/app/pull/5235",
             branch: "PROJ-869"
           }

    Ash.destroy!(Store.find(PullRequest, work_item_id: item.id))
    assert {:error, %{code: "no_pr", detail: message}} = ReviewCheck.enqueue(item.id)
    assert message =~ "Choose its PR"
    assert Repo.all(Oban.Job) == []
  end

  test "obsolete jobs cannot overwrite a newer check", %{item: item} do
    assert {:ok, _} = ReviewCheck.enqueue(item.id)
    [job] = Repo.all(Oban.Job)
    current = report()

    Store.update(current, %{
      review_check_token: Ash.UUID.generate(),
      review_check_text: "Newer report"
    })

    assert :ok = ReviewCheckWorker.perform(job)
    assert report().review_check_text == "Newer report"
    refute_received {:codex, _, _, _}
  end

  defp stub_health(mergeable, failed_checks, head \\ "abc") do
    Application.put_env(:minions, :pr_health_command, fn "gh", args, _ ->
      result =
        cond do
          "repos/example/app/pulls/5235" in args ->
            %{mergeable: mergeable, head: %{sha: head, ref: "PROJ-869"}}

          Enum.any?(args, &String.contains?(&1, "/check-runs?")) ->
            [
              %{
                check_runs:
                  Enum.map(
                    failed_checks,
                    &%{name: &1, status: "completed", conclusion: "failure"}
                  )
              }
            ]

          Enum.any?(args, &String.contains?(&1, "/status?")) ->
            [%{statuses: []}]
        end

      {Jason.encode!(result), 0}
    end)
  end
end
