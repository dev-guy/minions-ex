defmodule Minions.LocalGitTest do
  use Minions.DataCase, async: false
  use Oban.Testing, repo: Minions.Repo

  alias Minions.Workflow.{
    Actions,
    Store,
    Ticket,
    WorkItem,
    Checkout,
    Repository,
    ScanRoot
  }

  alias Minions.LocalGit.{Discovery, Command, Paths}

  setup do
    root = Path.join(System.tmp_dir!(), "minions-git-#{Ash.UUID.generate()}")
    File.mkdir_p!(root)
    root = Paths.canonical!(root)
    repo_path = Path.join(root, "checkout")
    File.mkdir_p!(repo_path)
    Command.git!(repo_path, ["init", "-b", "main"])

    Command.git!(repo_path, [
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.com",
      "commit",
      "--allow-empty",
      "-m",
      "Initial"
    ])

    Command.git!(repo_path, ["remote", "add", "origin", "git@github.com:example/app.git"])
    Store.create(ScanRoot, %{path: root})
    on_exit(fn -> File.rm_rf!(root) end)
    %{root: root, repo_path: repo_path}
  end

  test "discovery stops at repository and worktree roots and skips dependency directories", %{
    root: root,
    repo_path: repo_path
  } do
    worktree = Path.join(root, "linked")
    Command.git!(repo_path, ["worktree", "add", "-b", "linked", worktree])

    for parent <- [repo_path, worktree] do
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

    assert Enum.sort(Enum.map(Store.all(Checkout), & &1.path)) ==
             Enum.sort([repo_path, worktree])
  end

  test "local commits count commits that no remote branch contains", %{repo_path: repo_path} do
    # The initial commit is only local until a remote branch contains it.
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    assert checkout.local_commits == 1

    Command.git!(repo_path, ["update-ref", "refs/remotes/origin/main", "HEAD"])
    assert Discovery.refresh_known_checkout(checkout.id).local_commits == 0

    for message <- ["One", "Two"] do
      Command.git!(repo_path, [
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

    refreshed = Discovery.refresh_known_checkout(checkout.id)
    assert refreshed.local_commits == 2
    refute refreshed.dirty
  end

  test "a branch whose remote branch was deleted is marked upstream gone", %{repo_path: repo_path} do
    Command.git!(repo_path, ["update-ref", "refs/remotes/origin/main", "HEAD"])
    Command.git!(repo_path, ["branch", "--set-upstream-to", "origin/main", "main"])
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    refute checkout.upstream_gone

    Command.git!(repo_path, ["update-ref", "-d", "refs/remotes/origin/main"])
    assert Discovery.refresh_known_checkout(checkout.id).upstream_gone
  end

  test "lightweight refresh observes branch and dirty changes without a scan or GitHub request",
       %{repo_path: repo_path} do
    Discovery.scan()
    [checkout] = Store.all(Checkout)

    Store.update(checkout, %{
      pr_number: 42,
      pr_state: "MERGED",
      pr_draft: false,
      pr_url: "https://github.com/example/app/pull/42",
      pr_review_decision: "APPROVED",
      pr_approvals: [%{login: "reviewer"}],
      observed_at: DateTime.add(Store.now(), -11)
    })

    previous = Application.get_env(:minions, :checkout_pr_lookup)

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
      flunk("Local refresh must not contact GitHub")
    end)

    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)
    Command.git!(repo_path, ["switch", "-c", "TEST-99"])
    File.write!(Path.join(repo_path, "new.txt"), "unfinished work")

    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{})
    updated = Store.get(Checkout, checkout.id)
    assert updated.branch == "TEST-99"
    assert updated.dirty
    assert updated.available
    assert updated.repository_id == checkout.repository_id
    assert updated.pr_number == nil
    assert updated.pr_state == nil
    assert updated.pr_draft == nil
    assert updated.pr_url == nil
    assert updated.pr_review_decision == nil
    assert updated.pr_approvals == []
    assert DateTime.compare(updated.observed_at, checkout.observed_at) == :gt

    File.rm!(Path.join(repo_path, "new.txt"))
    assert {:ok, %{refreshed: 0}} = Actions.run(:refresh_git_state, %{})
    assert Store.get(Checkout, checkout.id).dirty
    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{force: true})
    refute Store.get(Checkout, checkout.id).dirty
    assert Command.git!(repo_path, ["branch", "--show-current"]) == "TEST-99"
  end

  test "a branch change clears the checkout's PR and looks up the new branch's PR, if any", %{
    repo_path: repo_path
  } do
    alias Minions.Integrations.CheckoutPullRequestWorker
    Discovery.scan()
    [checkout] = Store.all(Checkout)

    pr = %{pr_number: 42, pr_url: "https://github.com/example/app/pull/42", pr_choice: 42}
    checkout = Store.update(checkout, pr)
    assert checkout.pr_number == 42
    refute_enqueued(worker: CheckoutPullRequestWorker)

    Command.git!(repo_path, ["switch", "-c", "TEST-7"])
    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{force: true})
    updated = Store.get(Checkout, checkout.id)
    assert updated.branch == "TEST-7"
    assert {updated.pr_number, updated.pr_url, updated.pr_choice} == {nil, nil, nil}
    assert_enqueued(worker: CheckoutPullRequestWorker, args: %{checkout_id: checkout.id})

    previous = Application.get_env(:minions, :checkout_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)

    Application.put_env(:minions, :checkout_pr_lookup, fn "example/app", "TEST-7" ->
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

    assert :ok = perform_job(CheckoutPullRequestWorker, %{checkout_id: checkout.id})
    assert Store.get(Checkout, checkout.id).pr_number == 7

    # Any writer of the branch clears the PR; the new branch may have none.
    Store.update(Store.get(Checkout, checkout.id), %{branch: "TEST-8"})
    assert Store.get(Checkout, checkout.id).pr_number == nil
    Application.put_env(:minions, :checkout_pr_lookup, fn "example/app", "TEST-8" -> [] end)
    assert :ok = perform_job(CheckoutPullRequestWorker, %{checkout_id: checkout.id})
    updated = Store.get(Checkout, checkout.id)
    assert {updated.pr_number, updated.pr_error} == {nil, nil}
  end

  test "local refresh marks changed remotes unavailable without reassigning the repository", %{
    repo_path: repo_path
  } do
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    Command.git!(repo_path, ["remote", "set-url", "origin", "git@github.com:example/other.git"])

    assert {:ok, %{refreshed: 1}} = Actions.run(:refresh_git_state, %{force: true})
    updated = Store.get(Checkout, checkout.id)
    refute updated.available
    assert updated.repository_id == checkout.repository_id
    assert updated.error =~ "another repository"
  end

  test "removed checkouts stay hidden after discovery and are skipped by local refresh" do
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    assert {:ok, _} = Actions.run(:remove_checkout, %{checkout_id: checkout.id})
    Discovery.scan()
    assert Store.get(Checkout, checkout.id).removed_at
    assert {:ok, %{refreshed: 0}} = Actions.run(:refresh_git_state, %{force: true})
  end

  test "local refresh respects disabled scan roots", %{repo_path: repo_path} do
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    [root] = Store.all(ScanRoot)
    Store.update(root, %{enabled: false})
    File.write!(Path.join(repo_path, "new.txt"), "unfinished work")
    assert {:ok, %{refreshed: 0}} = Actions.run(:refresh_git_state, %{force: true})
    refute Store.get(Checkout, checkout.id).dirty
  end

  test "row refresh forces Git state and finds the current branch PR without refreshing other rows",
       %{repo_path: repo_path} do
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    Command.git!(repo_path, ["switch", "-c", "feat/current-work"])
    File.write!(Path.join(repo_path, "new.txt"), "unfinished work")

    other =
      Store.create(Checkout, %{
        path: "/tmp/unrelated-row",
        kind: "clone",
        repository_id: checkout.repository_id
      })

    previous = Application.get_env(:minions, :checkout_pr_lookup)
    owner = self()

    Application.put_env(:minions, :checkout_pr_lookup, fn repository, branch ->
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

    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)

    assert {:ok, %{}} = Actions.run(:refresh_checkout, %{checkout_id: checkout.id})
    assert_receive {:row_lookup, "example/app", "feat/current-work"}
    refute_receive {:row_lookup, _, _}
    updated = Store.get(Checkout, checkout.id)
    assert updated.branch == "feat/current-work"
    assert updated.dirty
    assert updated.pr_number == 133
    assert updated.pr_review_decision == "APPROVED"
    assert [%{"login" => "reviewer"}] = Enum.map(updated.pr_approvals, &Map.take(&1, ["login"]))
    assert updated.pr_approval_synced_at
    assert Store.get(Checkout, other.id).observed_at == nil
  end

  test "row refresh reports GitHub failure rather than claiming there is no PR", %{
    repo_path: repo_path
  } do
    Command.git!(repo_path, ["switch", "-c", "feature"])
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    previous = Application.get_env(:minions, :checkout_pr_lookup)

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
      Store.fail("github_read_failed", "GitHub unavailable")
    end)

    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)

    assert {:error, %{code: "checkout_refresh_failed"}} =
             Actions.run(:refresh_checkout, %{checkout_id: checkout.id})

    assert Store.get(Checkout, checkout.id).pr_error =~ "GitHub unavailable"
  end

  test "associates an externally started dirty checkout atomically without Git changes", %{
    repo_path: repo_path
  } do
    Command.git!(repo_path, ["switch", "-c", "existing-work"])
    File.write!(Path.join(repo_path, "external.txt"), "unfinished work")
    Discovery.scan()
    [checkout] = Store.all(Checkout)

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
    before = Command.git!(repo_path, ["status", "--porcelain"])

    assert {:ok, %{work_item_id: item_id}} =
             Actions.run(
               :reserve_existing_checkout,
               %{ticket_id: ticket.id, checkout_id: checkout.id},
               actor
             )

    item = Store.get(WorkItem, item_id)
    assert item.branch == "existing-work"
    assert item.status == "new"
    assert item.repository_id == checkout.repository_id
    assert Actions.active_reservation(item.id).checkout_id == checkout.id
    assert Command.git!(repo_path, ["branch", "--show-current"]) == "existing-work"
    assert Command.git!(repo_path, ["status", "--porcelain"]) == before
    assert File.read!(Path.join(repo_path, "external.txt")) == "unfinished work"
    [event] = Store.all(Minions.Workflow.Event)
    assert event.actor == actor.id

    assert {:error, %{code: "checkout_reserved"}} =
             Actions.run(
               :reserve_existing_checkout,
               %{ticket_id: other.id, checkout_id: checkout.id},
               actor
             )

    assert length(Store.all(WorkItem)) == 1
    assert length(Store.all(Minions.Workflow.Reservation)) == 1
    assert {:ok, _} = Actions.run(:release_checkout, %{work_item_id: item.id}, actor)

    assert {:ok, %{requires_work_item_choice: true, work_items: [%{id: ^item_id}]}} =
             Actions.run(
               :reserve_existing_checkout,
               %{ticket_id: ticket.id, checkout_id: checkout.id},
               actor
             )

    assert {:ok, %{work_item_id: ^item_id}} =
             Actions.run(
               :reserve_existing_checkout,
               %{ticket_id: ticket.id, checkout_id: checkout.id, work_item_id: item.id},
               actor
             )

    assert length(Store.all(WorkItem)) == 1
  end

  test "reserving a Linear result saves only the chosen ticket and rolls back on conflict" do
    Discovery.scan()
    [checkout] = Store.all(Checkout)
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
          :reserve_linear_checkout,
          %{checkout_id: checkout.id, issue_id: issue_id},
          actor
        )

      assert elem(result, 0) == expected
    end

    assert [ticket] = Store.all(Ticket)
    assert ticket.identifier == "TEST-100"
    assert [item] = Store.all(WorkItem)
    assert item.ticket_id == ticket.id
    assert Actions.active_reservation(item.id).checkout_id == checkout.id
    assert item.status == "new"
  end

  test "checkout scan finds branch PRs without a reservation and clears stale links", %{
    repo_path: repo_path
  } do
    Command.git!(repo_path, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :checkout_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)

    Application.put_env(:minions, :checkout_pr_lookup, fn repo, branch ->
      assert repo == "example/app"
      assert branch == "feature"
      [%{"number" => 42, "url" => "https://github.com/example/app/pull/42", "state" => "OPEN"}]
    end)

    Discovery.scan()
    [checkout] = Store.all(Checkout)
    assert checkout.pr_number == 42
    assert checkout.pr_url == "https://github.com/example/app/pull/42"
    assert Store.all(WorkItem) == []
    Command.git!(repo_path, ["switch", "-c", "no-pr"])

    Application.put_env(:minions, :checkout_pr_lookup, fn _, branch ->
      assert branch == "no-pr"
      []
    end)

    Discovery.scan()
    assert Store.get(Checkout, checkout.id).pr_url == nil

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
      Store.fail("github_read_failed", "GitHub unavailable")
    end)

    Discovery.scan()
    checkout = Store.get(Checkout, checkout.id)
    assert checkout.available
    assert checkout.pr_error == "GitHub unavailable"
  end

  test "checkout approvals record current approvers and dates, and clear revoked approvals", %{
    repo_path: repo_path
  } do
    Command.git!(repo_path, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :checkout_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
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
    [checkout] = Store.all(Checkout)
    assert checkout.pr_review_decision == "APPROVED"
    assert checkout.pr_title == "Approve the change"
    assert checkout.pr_body == "Adds the approval step."
    assert checkout.pr_state == "OPEN"
    assert checkout.pr_approval_synced_at

    assert checkout.pr_approvals == [
             %{"login" => "alice", "approved_at" => "2026-11-06T20:00:00Z"},
             %{"login" => "bob", "approved_at" => "2026-11-06T21:00:00Z"}
           ]

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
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

    Minions.Integrations.GitHub.sync_checkouts([checkout])
    updated = Store.get(Checkout, checkout.id)
    assert updated.pr_review_decision == "CHANGES_REQUESTED"
    assert updated.pr_approvals == []

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
      [%{"number" => 42, "url" => checkout.pr_url, "state" => "MERGED"}]
    end)

    Minions.Integrations.GitHub.sync_checkouts([updated])
    merged = Store.get(Checkout, checkout.id)
    assert merged.pr_state == "MERGED"
    assert merged.pr_url == checkout.pr_url

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ -> [] end)
    Minions.Integrations.GitHub.sync_checkouts([merged])
    cleared = Store.get(Checkout, checkout.id)
    assert cleared.pr_review_decision == nil
    assert cleared.pr_state == nil
    assert cleared.pr_approvals == []
    assert cleared.pr_approval_synced_at == nil
  end

  test "checkout PR metadata preserves draft, ready, merged and closed states", %{
    repo_path: repo_path
  } do
    Command.git!(repo_path, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :checkout_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)

    for {state, draft} <- [{"OPEN", true}, {"OPEN", false}, {"MERGED", false}, {"CLOSED", false}] do
      Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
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
      [checkout] = Store.all(Checkout)
      assert checkout.pr_state == state
      assert checkout.pr_draft == draft
    end
  end

  test "approval metadata is cleared when a lookup fails or becomes ambiguous", %{
    repo_path: repo_path
  } do
    Command.git!(repo_path, ["switch", "-c", "feature"])
    previous = Application.get_env(:minions, :checkout_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)
    Discovery.scan()
    [checkout] = Store.all(Checkout)

    checkout =
      Store.update(checkout, %{
        pr_url: "https://github.com/example/app/pull/42",
        pr_number: 42,
        pr_review_decision: "APPROVED",
        pr_approvals: [%{login: "alice"}]
      })

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
      Store.fail("github_read_failed", "GitHub unavailable")
    end)

    assert Minions.Integrations.GitHub.sync_checkouts([checkout]) == 1
    updated = Store.get(Checkout, checkout.id)
    assert updated.pr_error == "GitHub unavailable"
    assert updated.pr_review_decision == nil
    assert updated.pr_approvals == []

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
      [%{"number" => 1, "state" => "OPEN"}, %{"number" => 2, "state" => "OPEN"}]
    end)

    Minions.Integrations.GitHub.sync_checkouts([updated])
    ambiguous = Store.get(Checkout, checkout.id)
    assert ambiguous.pr_error =~ "Several PRs match this branch"
    assert ambiguous.pr_approvals == []
  end

  test "a checkout's chosen PR wins among several, and the default branch is never looked up",
       %{repo_path: repo_path} do
    previous = Application.get_env(:minions, :checkout_pr_lookup)
    on_exit(fn -> Application.put_env(:minions, :checkout_pr_lookup, previous) end)

    Application.put_env(:minions, :checkout_pr_lookup, fn _, _ ->
      flunk("the default branch must not be looked up")
    end)

    Discovery.scan()
    [checkout] = Store.all(Checkout)
    assert checkout.branch == "main"
    assert checkout.pr_number == nil
    assert checkout.pr_error == nil

    Command.git!(repo_path, ["switch", "-c", "feature"])

    prs = [
      %{"number" => 1, "url" => "https://github.com/example/app/pull/1", "state" => "MERGED"},
      %{"number" => 2, "url" => "https://github.com/example/app/pull/2", "state" => "CLOSED"}
    ]

    Application.put_env(:minions, :checkout_pr_lookup, fn _, "feature" -> prs end)
    Discovery.scan()
    checkout = Store.get(Checkout, checkout.id)
    assert checkout.pr_error =~ "Several PRs"

    Store.update(checkout, %{pr_choice: 1})

    assert Minions.Integrations.GitHub.sync_checkouts([
             Store.get(Checkout, checkout.id)
           ]) == 0

    assert Store.get(Checkout, checkout.id).pr_number == 1

    # A single open PR is picked even when finished PRs share the branch.
    Store.update(Store.get(Checkout, checkout.id), %{pr_choice: nil})
    open = %{"number" => 3, "url" => "https://github.com/example/app/pull/3", "state" => "OPEN"}
    Application.put_env(:minions, :checkout_pr_lookup, fn _, "feature" -> [open | prs] end)
    Minions.Integrations.GitHub.sync_checkouts([Store.get(Checkout, checkout.id)])
    assert Store.get(Checkout, checkout.id).pr_number == 3
  end

  test "discovery titles distinguish renamed checkouts and preserve user edits", %{
    repo_path: repo_path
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
    [checkout] = Store.all(Checkout)
    assert checkout.title == Path.basename(repo_path)

    assert {:ok, _} =
             Actions.run(:rename_checkout, %{
               checkout_id: checkout.id,
               title: "  My workspace  "
             })

    Discovery.scan()
    assert Store.get(Checkout, checkout.id).title == "My workspace"

    assert {:error, _} =
             Actions.run(:rename_checkout, %{checkout_id: checkout.id, title: "  "})

    assert Store.get(Checkout, checkout.id).title == "My workspace"
  end

  test "discovers clones and linked worktrees, including detached HEAD", %{
    root: root,
    repo_path: repo_path
  } do
    Command.git!(repo_path, ["worktree", "add", "--detach", Path.join(root, "linked")])
    Discovery.scan()
    checkouts = Store.all(Checkout)
    assert length(checkouts) == 2
    assert Enum.any?(checkouts, &(&1.kind == "worktree" && is_nil(&1.branch)))
    assert length(Store.all(Repository)) == 1
    Discovery.scan()
    assert length(Store.all(Checkout)) == 2
  end

  test "reserve makes no Git changes; unsafe preparation retains reservation", %{
    repo_path: repo_path
  } do
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    ticket = Store.create(Ticket, %{linear_id: "ticket", identifier: "PROJ-960", title: "Safety"})
    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: checkout.repository_id})

    assert {:ok, _} =
             Actions.run(:reserve_checkout, %{work_item_id: item.id, checkout_id: checkout.id})

    assert Command.git!(repo_path, ["branch", "--show-current"]) == "main"
    File.write!(Path.join(repo_path, "untracked.txt"), "keep me")

    assert {:error, %{code: "dirty_checkout"}} =
             Actions.run(:prepare_branch, %{work_item_id: item.id})

    assert Actions.active_reservation(item.id)
    assert File.read!(Path.join(repo_path, "untracked.txt")) == "keep me"
    assert Command.git!(repo_path, ["branch", "--show-current"]) == "main"
  end

  test "a work item reserved before its checkout switched branches follows the checkout", %{
    repo_path: repo_path
  } do
    saved =
      for key <- [:github_command, :checkout_pr_lookup],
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

    Application.put_env(:minions, :checkout_pr_lookup, fn _, branch ->
      if pr = prs[branch], do: [pr], else: []
    end)

    Application.put_env(:minions, :github_command, fn "gh", ["pr", "view", number | _], _ ->
      {branch, pr} = Enum.find(prs, fn {_, pr} -> to_string(pr["number"]) == number end)

      {Jason.encode!(Map.merge(pr, %{"headRefName" => branch, "headRefOid" => "sha#{number}"})),
       0}
    end)

    # The checkout is still on the previous ticket's branch when it is reserved.
    Command.git!(repo_path, ["switch", "-c", "old"])
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    ticket = Store.create(Ticket, %{linear_id: "ticket", identifier: "PROJ-2", title: "Next"})

    assert {:ok, %{work_item_id: item_id}} =
             Actions.run(
               :reserve_existing_checkout,
               %{
                 ticket_id: ticket.id,
                 checkout_id: checkout.id
               },
               %{id: "local_user"}
             )

    Minions.Integrations.GitHub.link(item_id, 1)
    assert Store.get(WorkItem, item_id).branch == "old"

    switch = fn branch ->
      Command.git!(repo_path, ["switch", "-c", branch])
      checkout = Discovery.refresh_known_checkout(checkout.id)
      assert Minions.Integrations.GitHub.sync_checkouts([checkout]) == 0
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

  test "disabling roots prevents reservation", %{repo_path: repo_path} do
    Discovery.scan()
    [checkout] = Store.all(Checkout)
    [root] = Store.all(ScanRoot)
    Store.update(root, %{enabled: false})
    assert_raise Minions.Workflow.Error, fn -> Discovery.validate!(checkout) end
    assert File.dir?(repo_path)
  end

  test "preparation advances local main and creates the ticket branch from freshly fetched main",
       ctx do
    item = preparation_fixture(ctx)
    latest = advance_remote_main(ctx)
    Command.git!(ctx.repo_path, ["switch", "-c", "previous-ticket"])

    assert {:ok, %{branch: "PROJ-960"}} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.repo_path, ["branch", "--show-current"]) == "PROJ-960"
    assert Command.git!(ctx.repo_path, ["rev-parse", "HEAD"]) == latest
    assert Command.git!(ctx.repo_path, ["rev-parse", "main"]) == latest
    assert Command.git!(ctx.repo_path, ["rev-parse", "origin/main"]) == latest
    assert Store.get(WorkItem, item.id).status == "new"
    assert Actions.active_reservation(item.id)
  end

  test "preparation fast-forwards main when it is already checked out", ctx do
    item = preparation_fixture(ctx)
    latest = advance_remote_main(ctx)
    assert {:ok, _} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.repo_path, ["rev-parse", "main"]) == latest
    assert Command.git!(ctx.repo_path, ["rev-parse", "HEAD"]) == latest
  end

  test "preparation preserves divergent main and does not create the ticket branch", ctx do
    item = preparation_fixture(ctx)
    advance_remote_main(ctx)
    commit_empty(ctx.repo_path, "Local-only work")
    local_main = Command.git!(ctx.repo_path, ["rev-parse", "main"])
    Command.git!(ctx.repo_path, ["switch", "-c", "previous-ticket"])

    assert {:error, %{code: "preparation_failed", detail: message}} =
             Actions.run(:prepare_branch, %{work_item_id: item.id})

    assert message =~ "Local main has commits absent from origin/main"
    assert Command.git!(ctx.repo_path, ["rev-parse", "main"]) == local_main
    assert Command.git!(ctx.repo_path, ["branch", "--show-current"]) == "previous-ticket"

    assert {_, 1} =
             Command.git(ctx.repo_path, ["show-ref", "--verify", "--quiet", "refs/heads/PROJ-960"])

    assert Store.get(WorkItem, item.id).preparation == "failed"
    assert Actions.active_reservation(item.id)
  end

  test "preparation creates missing local main from fetched main", ctx do
    item = preparation_fixture(ctx)
    latest = advance_remote_main(ctx)
    Command.git!(ctx.repo_path, ["switch", "-c", "previous-ticket"])
    Command.git!(ctx.repo_path, ["branch", "-D", "main"])
    assert {:ok, _} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.repo_path, ["rev-parse", "main"]) == latest
    assert Command.git!(ctx.repo_path, ["rev-parse", "HEAD"]) == latest
  end

  test "preparation can use an up-to-date main checked out in another worktree", ctx do
    item = preparation_fixture(ctx)
    Command.git!(ctx.repo_path, ["switch", "-c", "previous-ticket"])
    linked = Path.join(ctx.root, "main-worktree")
    Command.git!(ctx.repo_path, ["worktree", "add", linked, "main"])
    assert {:ok, _} = Actions.run(:prepare_branch, %{work_item_id: item.id})
    assert Command.git!(ctx.repo_path, ["branch", "--show-current"]) == "PROJ-960"
    assert Command.git!(linked, ["branch", "--show-current"]) == "main"
  end

  test "preparation refuses to change stale main in another worktree", ctx do
    item = preparation_fixture(ctx)
    old_main = Command.git!(ctx.repo_path, ["rev-parse", "main"])
    advance_remote_main(ctx)
    Command.git!(ctx.repo_path, ["switch", "-c", "previous-ticket"])
    linked = Path.join(ctx.root, "main-worktree")
    Command.git!(ctx.repo_path, ["worktree", "add", linked, "main"])

    assert {:error, %{code: "preparation_failed", detail: message}} =
             Actions.run(:prepare_branch, %{work_item_id: item.id})

    assert message =~ "main is open in another worktree"
    assert Command.git!(linked, ["rev-parse", "HEAD"]) == old_main
    assert Command.git!(ctx.repo_path, ["branch", "--show-current"]) == "previous-ticket"

    assert {_, 1} =
             Command.git(ctx.repo_path, ["show-ref", "--verify", "--quiet", "refs/heads/PROJ-960"])
  end

  test "reconciles an interrupted preparation without further Git changes", %{
    repo_path: repo_path
  } do
    Discovery.scan()
    [checkout] = Store.all(Checkout)

    ticket =
      Store.create(Ticket, %{linear_id: "recovery", identifier: "PROJ-960", title: "Recover"})

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: checkout.repository_id})

    assert {:ok, _} =
             Actions.run(:reserve_checkout, %{work_item_id: item.id, checkout_id: checkout.id})

    Store.update(item, %{preparation: "running"})
    Command.git!(repo_path, ["switch", "-c", "PROJ-960"])
    before_head = Command.git!(repo_path, ["rev-parse", "HEAD"])
    assert {:ok, %{succeeded: true}} = Actions.run(:reconcile_branch, %{work_item_id: item.id})
    assert Store.get(WorkItem, item.id).preparation == "succeeded"
    assert Command.git!(repo_path, ["rev-parse", "HEAD"]) == before_head
    assert Actions.active_reservation(item.id)
  end

  defp preparation_fixture(%{root: root, repo_path: repo_path}) do
    remote = Path.join(root, "remote.git")
    Command.git!(root, ["clone", "--bare", repo_path, remote])
    # Preserve the GitHub identity while fetching exclusively from a local fixture.
    Command.git!(repo_path, [
      "config",
      "url.file://#{remote}.insteadOf",
      "git@github.com:example/app.git"
    ])

    Discovery.scan()
    checkout = Enum.find(Store.all(Checkout), &(&1.path == repo_path))

    ticket =
      Store.create(Ticket, %{
        linear_id: "success",
        identifier: "PROJ-960",
        title: "Prepare safely"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: checkout.repository_id})

    assert {:ok, _} =
             Actions.run(:reserve_checkout, %{work_item_id: item.id, checkout_id: checkout.id})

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
