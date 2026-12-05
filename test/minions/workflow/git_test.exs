defmodule Minions.LocalGitTest do
  use Minions.DataCase, async: false
  use Oban.Testing, repo: Minions.Repo

  alias Minions.Workflow.{
    Actions,
    Store,
    Ticket,
    WorkItem,
    WorkingDirectory,
    Repository,
    ScanRoot
  }

  alias Minions.LocalGit.{Discovery, Command, Paths}

  setup do
    root = Path.join(System.tmp_dir!(), "minions-git-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    root = Paths.canonical!(root)
    checkout = Path.join(root, "checkout")
    File.mkdir_p!(checkout)
    Command.git!(checkout, ["init", "-b", "main"])

    Command.git!(checkout, [
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.com",
      "commit",
      "--allow-empty",
      "-m",
      "Initial"
    ])

    Command.git!(checkout, ["remote", "add", "origin", "git@github.com:example/app.git"])
    Store.create(ScanRoot, %{path: root})
    on_exit(fn -> File.rm_rf!(root) end)
    %{root: root, checkout: checkout}
  end

  test "discovery stops at repository and worktree roots and skips dependency directories", %{
    root: root,
    checkout: checkout
  } do
    worktree = Path.join(root, "linked")
    Command.git!(checkout, ["worktree", "add", "-b", "linked", worktree])

    for parent <- [checkout, worktree] do
      nested = Path.join(parent, "nested-repository")
      File.mkdir_p!(nested)
      Command.git!(nested, ["init", "-b", "main"])
      Command.git!(nested, ["remote", "add", "origin", "git@github.com:example/nested.git"])
    end

    for skip <-
          ~w(node_modules deps _build .next .cache .turbo .venv venv vendor dist build coverage) do
      nested = Path.join([root, skip, "hidden-repository"])
      File.mkdir_p!(nested)
      Command.git!(nested, ["init", "-b", "main"])
      Command.git!(nested, ["remote", "add", "origin", "git@github.com:example/hidden.git"])
    end

    assert %{discovered: 2} = Discovery.scan()

    assert Enum.sort(Enum.map(Store.all(WorkingDirectory), & &1.path)) ==
             Enum.sort([checkout, worktree])
  end

  test "local commits count commits that no remote branch contains", %{checkout: checkout} do
    # The initial commit is only local until a remote branch contains it.
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    assert directory.local_commits == 1

    Command.git!(checkout, ["update-ref", "refs/remotes/origin/main", "HEAD"])
    assert Discovery.refresh_known_directory(directory.id).local_commits == 0

    for message <- ["One", "Two"] do
      Command.git!(checkout, [
        "-c",
        "user.name=Test",
        "-c",
        "user.email=test@example.com",
        "commit",
        "--allow-empty",
        "-m",
        message
      ])
    end

    refreshed = Discovery.refresh_known_directory(directory.id)
    assert refreshed.local_commits == 2
    refute refreshed.dirty
  end

  test "a branch whose remote branch was deleted is marked upstream gone", %{checkout: checkout} do
    Command.git!(checkout, ["update-ref", "refs/remotes/origin/main", "HEAD"])
    Command.git!(checkout, ["branch", "--set-upstream-to", "origin/main", "main"])
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    refute directory.upstream_gone

    Command.git!(checkout, ["update-ref", "-d", "refs/remotes/origin/main"])
    assert Discovery.refresh_known_directory(directory.id).upstream_gone
  end

  test "lightweight refresh observes branch and dirty changes without a scan or GitHub request",
       %{checkout: checkout} do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)

    Store.update(directory, %{
      pr_number: 42,
      pr_state: "MERGED",
      pr_draft: false,
      pr_url: "https://github.com/example/app/pull/42",
      pr_review_decision: "APPROVED",
      pr_approvals: [%{login: "reviewer"}],
      observed_at: DateTime.add(Store.now(), -11)
    })

    previous = Application.get_env(:minions, :directory_pr_lookup)

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      flunk("Local refresh must not contact GitHub")
    end)

    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)
    Command.git!(checkout, ["switch", "-c", "TEST-99"])
    File.write!(Path.join(checkout, "new.txt"), "unfinished work")

    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{})
    updated = Store.get(WorkingDirectory, directory.id)
    assert updated.branch == "TEST-99"
    assert updated.dirty
    assert updated.available
    assert updated.repository_id == directory.repository_id
    assert updated.pr_number == nil
    assert updated.pr_state == nil
    assert updated.pr_draft == nil
    assert updated.pr_url == nil
    assert updated.pr_review_decision == nil
    assert updated.pr_approvals == []
    assert DateTime.compare(updated.observed_at, directory.observed_at) == :gt

    File.rm!(Path.join(checkout, "new.txt"))
    assert {:ok, %{refreshed: 0}} = Actions.run(:refresh_git_state, %{})
    assert Store.get(WorkingDirectory, directory.id).dirty
    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{force: true})
    refute Store.get(WorkingDirectory, directory.id).dirty
    assert Command.git!(checkout, ["branch", "--show-current"]) == "TEST-99"
  end

  test "a branch change clears the directory's PR and looks up the new branch's PR, if any", %{
    checkout: checkout
  } do
    alias Minions.Integrations.DirectoryPullRequestWorker
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)

    pr = %{pr_number: 42, pr_url: "https://github.com/example/app/pull/42", pr_choice: 42}
    directory = Store.update(directory, pr)
    assert directory.pr_number == 42
    refute_enqueued(worker: DirectoryPullRequestWorker)

    Command.git!(checkout, ["switch", "-c", "TEST-7"])
    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{force: true})
    updated = Store.get(WorkingDirectory, directory.id)
    assert updated.branch == "TEST-7"
    assert {updated.pr_number, updated.pr_url, updated.pr_choice} == {nil, nil, nil}
    assert_enqueued(worker: DirectoryPullRequestWorker, args: %{directory_id: directory.id})

    previous = Application.get_env(:minions, :directory_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)

    Application.put_env(:minions, :directory_pr_lookup, fn "example/app", "TEST-7" ->
      [
        %{
          "number" => 7,
          "url" => "https://github.com/example/app/pull/7",
          "title" => "Seven",
          "body" => "",
          "state" => "OPEN",
          "isDraft" => false
        }
      ]
    end)

    assert :ok = perform_job(DirectoryPullRequestWorker, %{directory_id: directory.id})
    assert Store.get(WorkingDirectory, directory.id).pr_number == 7

    # Any writer of the branch clears the PR; the new branch may have none.
    Store.update(Store.get(WorkingDirectory, directory.id), %{branch: "TEST-8"})
    assert Store.get(WorkingDirectory, directory.id).pr_number == nil
    Application.put_env(:minions, :directory_pr_lookup, fn "example/app", "TEST-8" -> [] end)
    assert :ok = perform_job(DirectoryPullRequestWorker, %{directory_id: directory.id})
    updated = Store.get(WorkingDirectory, directory.id)
    assert {updated.pr_number, updated.pr_error} == {nil, nil}
  end

  test "local refresh marks changed remotes unavailable without reassigning the repository", %{
    checkout: checkout
  } do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    Command.git!(checkout, ["remote", "set-url", "origin", "git@github.com:example/other.git"])

    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{force: true})
    updated = Store.get(WorkingDirectory, directory.id)
    refute updated.available
    assert updated.repository_id == directory.repository_id
    assert updated.error =~ "another repository"
  end

  test "removed directories stay hidden after discovery and are skipped by local refresh" do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    assert {:ok, _} = Actions.run(:remove_directory, %{directory_id: directory.id})
    Discovery.scan()
    assert Store.get(WorkingDirectory, directory.id).removed_at
    assert {:ok, %{refreshed: 0}} = Actions.run(:refresh_git_state, %{force: true})
  end

  test "local refresh respects disabled scan roots", %{checkout: checkout} do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    [root] = Store.all(ScanRoot)
    Store.update(root, %{enabled: false})
    File.write!(Path.join(checkout, "new.txt"), "unfinished work")
    assert {:ok, %{refreshed: 0}} = Actions.run(:refresh_git_state, %{force: true})
    refute Store.get(WorkingDirectory, directory.id).dirty
  end

  test "row refresh forces Git state and finds the current branch PR without refreshing other rows",
       %{checkout: checkout} do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    Command.git!(checkout, ["switch", "-c", "feat/current-work"])
    File.write!(Path.join(checkout, "new.txt"), "unfinished work")

    other =
      Store.create(WorkingDirectory, %{
        path: "/tmp/unrelated-row",
        kind: "clone",
        repository_id: directory.repository_id
      })

    previous = Application.get_env(:minions, :directory_pr_lookup)
    owner = self()

    Application.put_env(:minions, :directory_pr_lookup, fn repository, branch ->
      send(owner, {:row_lookup, repository, branch})

      [
        %{
          "number" => 133,
          "url" => "https://github.com/example/app/pull/133",
          "state" => "OPEN",
          "reviewDecision" => "APPROVED",
          "approvalReviews" => [
            %{
              "author" => %{"login" => "reviewer"},
              "state" => "APPROVED",
              "submittedAt" => "2026-11-07T00:00:00Z"
            }
          ]
        }
      ]
    end)

    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)

    assert {:ok, %{}} = Actions.run(:refresh_directory, %{directory_id: directory.id})
    assert_receive {:row_lookup, "example/app", "feat/current-work"}
    refute_receive {:row_lookup, _, _}
    updated = Store.get(WorkingDirectory, directory.id)
    assert updated.branch == "feat/current-work"
    assert updated.dirty
    assert updated.pr_number == 133
    assert updated.pr_review_decision == "APPROVED"
    assert [%{"login" => "reviewer"}] = Enum.map(updated.pr_approvals, &Map.take(&1, ["login"]))
    assert updated.pr_approval_synced_at
    assert Store.get(WorkingDirectory, other.id).observed_at == nil
  end

  test "row refresh reports GitHub failure rather than claiming there is no PR", %{
    checkout: checkout
  } do
    Command.git!(checkout, ["switch", "-c", "feature"])
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    previous = Application.get_env(:minions, :directory_pr_lookup)

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      Store.fail("github_read_failed", "GitHub unavailable")
    end)

    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)

    assert {:error, %{code: "directory_refresh_failed"}} =
             Actions.run(:refresh_directory, %{directory_id: directory.id})

    assert Store.get(WorkingDirectory, directory.id).pr_error =~ "GitHub unavailable"
  end

  test "associates an externally started dirty checkout atomically without Git changes", %{
    checkout: checkout
  } do
    Command.git!(checkout, ["switch", "-c", "existing-work"])
    File.write!(Path.join(checkout, "external.txt"), "unfinished work")
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)

    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "TEST-42",
        title: "External work"
      })

    other =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "TEST-43",
        title: "Other work"
      })

    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "external@example.test"})
    before = Command.git!(checkout, ["status", "--porcelain"])

    assert {:ok, %{work_item_id: item_id}} =
             Actions.run(
               :reserve_existing_directory,
               %{ticket_id: ticket.id, directory_id: directory.id},
               actor
             )

    item = Store.get(WorkItem, item_id)
    assert item.branch == "existing-work"
    assert item.status == "new"
    assert item.repository_id == directory.repository_id
    assert Actions.active_reservation(item.id).directory_id == directory.id
    assert Command.git!(checkout, ["branch", "--show-current"]) == "existing-work"
    assert Command.git!(checkout, ["status", "--porcelain"]) == before
    assert File.read!(Path.join(checkout, "external.txt")) == "unfinished work"
    [event] = Store.all(Minions.Workflow.Event)
    assert event.actor == actor.id

    assert {:error, %{code: "directory_reserved"}} =
             Actions.run(
               :reserve_existing_directory,
               %{ticket_id: other.id, directory_id: directory.id},
               actor
             )

    assert length(Store.all(WorkItem)) == 1
    assert length(Store.all(Minions.Workflow.Reservation)) == 1
    assert {:ok, _} = Actions.run(:release_directory, %{work_item_id: item.id}, actor)

    assert {:ok, %{requires_work_item_choice: true, work_items: [%{id: ^item_id}]}} =
             Actions.run(
               :reserve_existing_directory,
               %{ticket_id: ticket.id, directory_id: directory.id},
               actor
             )

    assert {:ok, %{work_item_id: ^item_id}} =
             Actions.run(
               :reserve_existing_directory,
               %{ticket_id: ticket.id, directory_id: directory.id, work_item_id: item.id},
               actor
             )

    assert length(Store.all(WorkItem)) == 1
  end

  test "reserving a Linear result saves only the chosen ticket and rolls back on conflict" do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "linear-reservation@example.test"})
    Minions.Integrations.Linear.save_tokens(actor, %{"access_token" => "user-token"})
    previous = Application.get_env(:minions, :linear_req_options, [])
    Application.put_env(:minions, :linear_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.put_env(:minions, :linear_req_options, previous) end)

    for {identifier, expected} <- [{"TEST-100", :ok}, {"TEST-101", :error}] do
      issue_id = Ash.UUID.generate()

      Req.Test.expect(__MODULE__, fn conn ->
        assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer user-token"]
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert Jason.decode!(body)["variables"]["id"] == issue_id

        Req.Test.json(conn, %{
          data: %{
            issue: %{
              id: issue_id,
              identifier: identifier,
              title: "Chosen from Linear",
              url: "https://linear.app/test/issue/#{identifier}",
              state: %{name: "Todo"}
            }
          }
        })
      end)

      result =
        Actions.run(
          :reserve_linear_directory,
          %{directory_id: directory.id, issue_id: issue_id},
          actor
        )

      assert elem(result, 0) == expected
    end

    assert [ticket] = Store.all(Ticket)
    assert ticket.identifier == "TEST-100"
    assert [item] = Store.all(WorkItem)
    assert item.ticket_id == ticket.id
    assert Actions.active_reservation(item.id).directory_id == directory.id
    assert item.status == "new"
  end

  test "directory scan finds branch PRs without a reservation and clears stale links", %{
    checkout: checkout
  } do
    Command.git!(checkout, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :directory_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)

    Application.put_env(:minions, :directory_pr_lookup, fn repo, branch ->
      assert repo == "example/app"
      assert branch == "feature"
      [%{"number" => 42, "url" => "https://github.com/example/app/pull/42", "state" => "OPEN"}]
    end)

    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    assert directory.pr_number == 42
    assert directory.pr_url == "https://github.com/example/app/pull/42"
    assert Store.all(WorkItem) == []
    Command.git!(checkout, ["switch", "-c", "no-pr"])

    Application.put_env(:minions, :directory_pr_lookup, fn _, branch ->
      assert branch == "no-pr"
      []
    end)

    Discovery.scan()
    assert Store.get(WorkingDirectory, directory.id).pr_url == nil

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      Store.fail("github_read_failed", "GitHub unavailable")
    end)

    Discovery.scan()
    directory = Store.get(WorkingDirectory, directory.id)
    assert directory.available
    assert directory.pr_error == "GitHub unavailable"
  end

  test "directory approvals record current approvers and dates, and clear revoked approvals", %{
    checkout: checkout
  } do
    Command.git!(checkout, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :directory_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      [
        %{
          "number" => 42,
          "url" => "https://github.com/example/app/pull/42",
          "title" => "Approve the change",
          "body" => "Adds the approval step.",
          "state" => "OPEN",
          "reviewDecision" => "APPROVED",
          "approvalReviews" => [
            %{
              "author" => %{"login" => "alice"},
              "state" => "APPROVED",
              "submittedAt" => "2026-11-06T20:00:00Z"
            },
            %{
              "author" => %{"login" => "bob"},
              "state" => "APPROVED",
              "submittedAt" => "2026-11-06T21:00:00Z"
            },
            %{
              "author" => %{"login" => "bot"},
              "state" => "COMMENTED",
              "submittedAt" => "2026-11-06T22:00:00Z"
            }
          ]
        }
      ]
    end)

    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    assert directory.pr_review_decision == "APPROVED"
    assert directory.pr_title == "Approve the change"
    assert directory.pr_body == "Adds the approval step."
    assert directory.pr_state == "OPEN"
    assert directory.pr_approval_synced_at

    assert directory.pr_approvals == [
             %{"login" => "alice", "approved_at" => "2026-11-06T20:00:00Z"},
             %{"login" => "bob", "approved_at" => "2026-11-06T21:00:00Z"}
           ]

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      [
        %{
          "number" => 42,
          "url" => "https://github.com/example/app/pull/42",
          "state" => "OPEN",
          "reviewDecision" => "CHANGES_REQUESTED",
          "approvalReviews" => [
            %{"author" => %{"login" => "alice"}, "state" => "CHANGES_REQUESTED"},
            %{"author" => %{"login" => "bob"}, "state" => "DISMISSED"}
          ]
        }
      ]
    end)

    Minions.Integrations.GitHub.sync_directories([directory])
    updated = Store.get(WorkingDirectory, directory.id)
    assert updated.pr_review_decision == "CHANGES_REQUESTED"
    assert updated.pr_approvals == []

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      [%{"number" => 42, "url" => directory.pr_url, "state" => "MERGED"}]
    end)

    Minions.Integrations.GitHub.sync_directories([updated])
    merged = Store.get(WorkingDirectory, directory.id)
    assert merged.pr_state == "MERGED"
    assert merged.pr_url == directory.pr_url

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ -> [] end)
    Minions.Integrations.GitHub.sync_directories([merged])
    cleared = Store.get(WorkingDirectory, directory.id)
    assert cleared.pr_review_decision == nil
    assert cleared.pr_state == nil
    assert cleared.pr_approvals == []
    assert cleared.pr_approval_synced_at == nil
  end

  test "directory PR metadata preserves draft, ready, merged and closed states", %{
    checkout: checkout
  } do
    Command.git!(checkout, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :directory_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)

    for {state, draft} <- [{"OPEN", true}, {"OPEN", false}, {"MERGED", false}, {"CLOSED", false}] do
      Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
        [
          %{
            "number" => 42,
            "url" => "https://github.com/example/app/pull/42",
            "state" => state,
            "isDraft" => draft
          }
        ]
      end)

      Discovery.scan()
      [directory] = Store.all(WorkingDirectory)
      assert directory.pr_state == state
      assert directory.pr_draft == draft
    end
  end

  test "approval metadata is cleared when a lookup fails or becomes ambiguous", %{
    checkout: checkout
  } do
    Command.git!(checkout, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :directory_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)

    directory =
      Store.update(directory, %{
        pr_url: "https://github.com/example/app/pull/42",
        pr_number: 42,
        pr_review_decision: "APPROVED",
        pr_approvals: [%{login: "alice"}]
      })

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      Store.fail("github_read_failed", "GitHub unavailable")
    end)

    assert Minions.Integrations.GitHub.sync_directories([directory]) == 1
    updated = Store.get(WorkingDirectory, directory.id)
    assert updated.pr_error == "GitHub unavailable"
    assert updated.pr_review_decision == nil
    assert updated.pr_approvals == []

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      [%{"number" => 1, "state" => "OPEN"}, %{"number" => 2, "state" => "OPEN"}]
    end)

    Minions.Integrations.GitHub.sync_directories([updated])
    ambiguous = Store.get(WorkingDirectory, directory.id)
    assert ambiguous.pr_error =~ "Several PRs match this branch"
    assert ambiguous.pr_approvals == []
  end

  test "a directory's chosen PR wins among several, and the default branch is never looked up",
       %{checkout: checkout} do
    previous = Application.get_env(:minions, :directory_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :directory_pr_lookup, previous) end)

    Application.put_env(:minions, :directory_pr_lookup, fn _, _ ->
      flunk("the default branch must not be looked up")
    end)

    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    assert directory.branch == "main"
    assert directory.pr_number == nil
    assert directory.pr_error == nil

    Command.git!(checkout, ["switch", "-c", "feature"])

    prs = [
      %{"number" => 1, "url" => "https://github.com/example/app/pull/1", "state" => "MERGED"},
      %{"number" => 2, "url" => "https://github.com/example/app/pull/2", "state" => "CLOSED"}
    ]

    Application.put_env(:minions, :directory_pr_lookup, fn _, "feature" -> prs end)
    Discovery.scan()
    directory = Store.get(WorkingDirectory, directory.id)
    assert directory.pr_error =~ "Several PRs"

    Store.update(directory, %{pr_choice: 1})

    assert Minions.Integrations.GitHub.sync_directories([
             Store.get(WorkingDirectory, directory.id)
           ]) == 0

    assert Store.get(WorkingDirectory, directory.id).pr_number == 1

    # A single open PR is picked even when finished PRs share the branch.
    Store.update(Store.get(WorkingDirectory, directory.id), %{pr_choice: nil})
    open = %{"number" => 3, "url" => "https://github.com/example/app/pull/3", "state" => "OPEN"}
    Application.put_env(:minions, :directory_pr_lookup, fn _, "feature" -> [open | prs] end)
    Minions.Integrations.GitHub.sync_directories([Store.get(WorkingDirectory, directory.id)])
    assert Store.get(WorkingDirectory, directory.id).pr_number == 3
  end

  test "discovery titles distinguish renamed checkouts and preserve user edits", %{
    checkout: checkout
  } do
    assert Discovery.suggested_title("/work/x7", "team/webapp", "/work") == "x7"

    assert Discovery.suggested_title(
             "/work/x8/webapp",
             "team/webapp",
             "/work"
           ) == "x8"

    assert Discovery.suggested_title(
             "/work/react-pdf-highlighter",
             "team/react-pdf-highlighter",
             "/work"
           ) == "react-pdf-highlighter"

    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    assert directory.title == Path.basename(checkout)

    assert {:ok, _} =
             Actions.run(:rename_directory, %{
               directory_id: directory.id,
               title: "  My workspace  "
             })

    Discovery.scan()
    assert Store.get(WorkingDirectory, directory.id).title == "My workspace"

    assert {:error, _} =
             Actions.run(:rename_directory, %{directory_id: directory.id, title: "  "})

    assert Store.get(WorkingDirectory, directory.id).title == "My workspace"
  end

  test "discovers clones and linked worktrees, including detached HEAD", %{
    root: root,
    checkout: checkout
  } do
    Command.git!(checkout, ["worktree", "add", "--detach", Path.join(root, "linked")])
    Discovery.scan()
    directories = Store.all(WorkingDirectory)
    assert length(directories) == 2
    assert Enum.any?(directories, &(&1.kind == "worktree" && is_nil(&1.branch)))
    assert length(Store.all(Repository)) == 1
    Discovery.scan()
    assert length(Store.all(WorkingDirectory)) == 2
  end

  test "reserve makes no Git changes; unsafe preparation retains reservation", %{
    checkout: checkout
  } do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    ticket = Store.create(Ticket, %{linear_id: "ticket", identifier: "PROJ-960", title: "Safety"})
    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: directory.repository_id})

    assert {:ok, _} =
             Actions.run(:reserve_directory, %{work_item_id: item.id, directory_id: directory.id})

    assert Command.git!(checkout, ["branch", "--show-current"]) == "main"
    File.write!(Path.join(checkout, "untracked.txt"), "keep me")

    assert {:error, %{code: "dirty_checkout"}} =
             Actions.run(:prepare_branch, %{work_item_id: item.id})

    assert Actions.active_reservation(item.id)
    assert File.read!(Path.join(checkout, "untracked.txt")) == "keep me"
    assert Command.git!(checkout, ["branch", "--show-current"]) == "main"
  end

  test "a work item reserved before its checkout switched branches follows the checkout", %{
    checkout: checkout
  } do
    saved =
      for key <- [:github_command, :directory_pr_lookup],
          do: {key, Application.fetch_env(:minions, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, value} -> Application.put_env(:minions, key, value)
          :error -> Application.delete_env(:minions, key)
        end
      end
    end)

    prs = %{
      "old" => %{
        "number" => 1,
        "state" => "MERGED",
        "url" => "https://github.com/example/app/pull/1"
      },
      "new" => %{
        "number" => 2,
        "state" => "OPEN",
        "url" => "https://github.com/example/app/pull/2"
      },
      "coworker" => %{
        "number" => 3,
        "state" => "OPEN",
        "url" => "https://github.com/example/app/pull/3"
      }
    }

    Application.put_env(:minions, :directory_pr_lookup, fn _, branch ->
      if pr = prs[branch], do: [pr], else: []
    end)

    Application.put_env(:minions, :github_command, fn "gh", ["pr", "view", number | _], _ ->
      {branch, pr} = Enum.find(prs, fn {_, pr} -> to_string(pr["number"]) == number end)

      {Jason.encode!(Map.merge(pr, %{"headRefName" => branch, "headRefOid" => "sha#{number}"})),
       0}
    end)

    # The checkout is still on the previous ticket's branch when it is reserved.
    Command.git!(checkout, ["switch", "-c", "old"])
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    ticket = Store.create(Ticket, %{linear_id: "ticket", identifier: "PROJ-2", title: "Next"})

    assert {:ok, %{work_item_id: item_id}} =
             Actions.run(
               :reserve_existing_directory,
               %{
                 ticket_id: ticket.id,
                 directory_id: directory.id
               },
               %{id: "local_user"}
             )

    Minions.Integrations.GitHub.link(item_id, 1)
    assert Store.get(WorkItem, item_id).branch == "old"

    switch = fn branch ->
      Command.git!(checkout, ["switch", "-c", branch])
      directory = Discovery.refresh_known_directory(directory.id)
      assert Minions.Integrations.GitHub.sync_directories([directory]) == 0
      item = Store.get(WorkItem, item_id)
      pr = Store.find(Minions.Workflow.PullRequest, work_item_id: item_id)
      {item.branch, pr && pr.number}
    end

    # A finished PR does not anchor the work item; a branch without a PR drops it.
    assert switch.("empty") == {"empty", nil}
    assert switch.("new") == {"new", 2}

    # An open PR anchors it: testing another branch in the checkout does not retarget it.
    assert switch.("coworker") == {"new", 2}

    # So does a branch named for one of its tickets.
    Ash.destroy!(Store.find(Minions.Workflow.PullRequest, work_item_id: item_id))
    Store.update(Store.get(WorkItem, item_id), %{branch: "PROJ-2"})
    assert switch.("other") == {"PROJ-2", nil}
  end

  test "symlinks escaping scan roots are rejected", %{root: root} do
    File.ln_s!("/", Path.join(root, "outside"))
    assert_raise Minions.Workflow.Error, fn -> Paths.allowed!(Path.join(root, "outside")) end
  end

  test "disabling roots prevents reservation", %{checkout: checkout} do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)
    [root] = Store.all(ScanRoot)
    Store.update(root, %{enabled: false})
    assert_raise Minions.Workflow.Error, fn -> Discovery.validate!(directory) end
    assert File.dir?(checkout)
  end

  test "preparation advances local main and creates the ticket branch from freshly fetched main",
       ctx do
    item = preparation_fixture(ctx)
    latest = advance_remote_main(ctx)
    Command.git!(ctx.checkout, ["switch", "-c", "previous-ticket"])

    assert {:ok, %{branch: "PROJ-960"}} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.checkout, ["branch", "--show-current"]) == "PROJ-960"
    assert Command.git!(ctx.checkout, ["rev-parse", "HEAD"]) == latest
    assert Command.git!(ctx.checkout, ["rev-parse", "main"]) == latest
    assert Command.git!(ctx.checkout, ["rev-parse", "origin/main"]) == latest
    assert Store.get(WorkItem, item.id).status == "new"
    assert Actions.active_reservation(item.id)
  end

  test "preparation fast-forwards main when it is already checked out", ctx do
    item = preparation_fixture(ctx)
    latest = advance_remote_main(ctx)
    assert {:ok, _} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.checkout, ["rev-parse", "main"]) == latest
    assert Command.git!(ctx.checkout, ["rev-parse", "HEAD"]) == latest
  end

  test "preparation preserves divergent main and does not create the ticket branch", ctx do
    item = preparation_fixture(ctx)
    advance_remote_main(ctx)
    commit_empty(ctx.checkout, "Local-only work")
    local_main = Command.git!(ctx.checkout, ["rev-parse", "main"])
    Command.git!(ctx.checkout, ["switch", "-c", "previous-ticket"])

    assert {:error, %{code: "preparation_failed", detail: message}} =
             Actions.run(:prepare_branch, %{work_item_id: item.id})

    assert message =~ "Local main has commits absent from origin/main"
    assert Command.git!(ctx.checkout, ["rev-parse", "main"]) == local_main
    assert Command.git!(ctx.checkout, ["branch", "--show-current"]) == "previous-ticket"

    assert {_, 1} =
             Command.git(ctx.checkout, ["show-ref", "--verify", "--quiet", "refs/heads/PROJ-960"])

    assert Store.get(WorkItem, item.id).preparation == "failed"
    assert Actions.active_reservation(item.id)
  end

  test "preparation creates missing local main from fetched main", ctx do
    item = preparation_fixture(ctx)
    latest = advance_remote_main(ctx)
    Command.git!(ctx.checkout, ["switch", "-c", "previous-ticket"])
    Command.git!(ctx.checkout, ["branch", "-D", "main"])
    assert {:ok, _} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.checkout, ["rev-parse", "main"]) == latest
    assert Command.git!(ctx.checkout, ["rev-parse", "HEAD"]) == latest
  end

  test "preparation can use an up-to-date main checked out in another worktree", ctx do
    item = preparation_fixture(ctx)
    Command.git!(ctx.checkout, ["switch", "-c", "previous-ticket"])
    linked = Path.join(ctx.root, "main-worktree")
    Command.git!(ctx.checkout, ["worktree", "add", linked, "main"])
    assert {:ok, _} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.checkout, ["branch", "--show-current"]) == "PROJ-960"
    assert Command.git!(linked, ["branch", "--show-current"]) == "main"
  end

  test "preparation refuses to change stale main in another worktree", ctx do
    item = preparation_fixture(ctx)
    old_main = Command.git!(ctx.checkout, ["rev-parse", "main"])
    advance_remote_main(ctx)
    Command.git!(ctx.checkout, ["switch", "-c", "previous-ticket"])
    linked = Path.join(ctx.root, "main-worktree")
    Command.git!(ctx.checkout, ["worktree", "add", linked, "main"])

    assert {:error, %{code: "preparation_failed", detail: message}} =
             Actions.run(:prepare_branch, %{work_item_id: item.id})

    assert message =~ "main is open in another worktree"
    assert Command.git!(linked, ["rev-parse", "HEAD"]) == old_main
    assert Command.git!(ctx.checkout, ["branch", "--show-current"]) == "previous-ticket"

    assert {_, 1} =
             Command.git(ctx.checkout, ["show-ref", "--verify", "--quiet", "refs/heads/PROJ-960"])
  end

  test "reconciles an interrupted preparation without further Git changes", %{checkout: checkout} do
    Discovery.scan()
    [directory] = Store.all(WorkingDirectory)

    ticket =
      Store.create(Ticket, %{linear_id: "recovery", identifier: "PROJ-960", title: "Recover"})

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: directory.repository_id})

    assert {:ok, _} =
             Actions.run(:reserve_directory, %{work_item_id: item.id, directory_id: directory.id})

    Store.update(item, %{preparation: "running"})
    Command.git!(checkout, ["switch", "-c", "PROJ-960"])
    before_head = Command.git!(checkout, ["rev-parse", "HEAD"])
    assert {:ok, %{succeeded: true}} = Actions.run(:reconcile_branch, %{work_item_id: item.id})
    assert Store.get(WorkItem, item.id).preparation == "succeeded"
    assert Command.git!(checkout, ["rev-parse", "HEAD"]) == before_head
    assert Actions.active_reservation(item.id)
  end

  defp preparation_fixture(%{root: root, checkout: checkout}) do
    remote = Path.join(root, "remote.git")
    Command.git!(root, ["clone", "--bare", checkout, remote])
    # Preserve the GitHub identity while fetching exclusively from a local fixture.
    Command.git!(checkout, [
      "config",
      "url.file://#{remote}.insteadOf",
      "git@github.com:example/app.git"
    ])

    Discovery.scan()
    directory = Enum.find(Store.all(WorkingDirectory), &(&1.path == checkout))

    ticket =
      Store.create(Ticket, %{
        linear_id: "success",
        identifier: "PROJ-960",
        title: "Prepare safely"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: directory.repository_id})

    assert {:ok, _} =
             Actions.run(:reserve_directory, %{work_item_id: item.id, directory_id: directory.id})

    item
  end

  defp advance_remote_main(%{root: root}) do
    upstream = Path.join(root, "upstream")
    Command.git!(root, ["clone", Path.join(root, "remote.git"), upstream])
    commit_empty(upstream, "New upstream main")
    Command.git!(upstream, ["push", "origin", "main"])
    Command.git!(upstream, ["rev-parse", "HEAD"])
  end

  defp commit_empty(path, message) do
    Command.git!(path, [
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.com",
      "commit",
      "--allow-empty",
      "-m",
      message
    ])
  end
end
