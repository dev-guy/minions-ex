defmodule Minions.WorkflowTest do
  use Minions.DataCase, async: false

  alias Minions.Workflow.{
    Actions,
    Ticket,
    Repository,
    WorkingDirectory,
    WorkItem,
    Reservation,
    Event,
    ReviewCycle,
    Credential
  }

  alias Minions.Workflow.Store

  setup do
    ticket =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-960",
        title: "Keep the full title visible"
      })

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id})

    directory =
      Store.create(WorkingDirectory, %{
        path: "/tmp/test-checkout",
        kind: "clone",
        repository_id: repo.id
      })

    %{ticket: ticket, repo: repo, item: item, directory: directory}
  end

  test "removing directories preserves history, supports restore, and protects active reservations",
       %{item: item, directory: directory} do
    reservation = Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    assert {:error, %{code: "directory_reserved"}} =
             Actions.run(:remove_directory, %{directory_id: directory.id})

    assert Store.get(WorkingDirectory, directory.id).removed_at == nil

    assert {:ok, _} = Actions.run(:release_directory, %{work_item_id: item.id})
    assert {:ok, _} = Actions.run(:remove_directory, %{directory_id: directory.id})
    assert Store.get(WorkingDirectory, directory.id).removed_at
    assert Store.get(Reservation, reservation.id).released_at
    assert Store.get(WorkItem, item.id).id == item.id

    assert {:error, %{code: "directory_removed"}} =
             Actions.run(:reserve_directory, %{work_item_id: item.id, directory_id: directory.id})

    assert {:ok, _} = Actions.run(:restore_directory, %{directory_id: directory.id})
    assert Store.get(WorkingDirectory, directory.id).removed_at == nil
  end

  test "work-item priority defaults to none and can be updated independently of status", %{
    item: item
  } do
    assert item.priority == 0
    assert {:ok, _} = Actions.run(:set_priority, %{work_item_id: item.id, priority: 1})
    updated = Store.get(WorkItem, item.id)
    assert updated.priority == 1
    assert updated.status == item.status
    assert [%{kind: "priority_updated"}] = Store.all(Event)
    assert {:error, _} = Actions.run(:set_priority, %{work_item_id: item.id, priority: 5})
    assert Store.get(WorkItem, item.id).priority == 1
    assert {:ok, _} = Actions.run(:set_priority, %{work_item_id: item.id, priority: 0})
    assert Store.get(WorkItem, item.id).priority == 0
  end

  test "any workflow status can be selected from any other status without reservation or merge evidence",
       %{item: item} do
    for from <- Actions.statuses(), target <- Actions.statuses() do
      Store.update(Store.get(WorkItem, item.id), %{status: from})

      assert {:ok, _} =
               Actions.run(:transition, %{
                 work_item_id: item.id,
                 expected_status: from,
                 target: target
               })

      assert Store.get(WorkItem, item.id).status == target
    end
  end

  test "accounted-for feedback with GitHub changes requested recommends a manual check without scheduling Codex",
       %{item: item} do
    report =
      Store.create(Minions.Workflow.PrReport, %{
        url: "https://github.com/example/app/pull/1",
        review_check_status: "complete",
        review_check_actionable: false,
        review_check_text: "All findings have a later commit or rebuttal.",
        review_checked_at: Store.now()
      })

    pr =
      Store.create(Minions.Workflow.PullRequest, %{
        work_item_id: item.id,
        number: 1,
        url: "https://github.com/example/app/pull/1",
        state: "OPEN",
        head: "PROJ-960",
        head_sha: "abc",
        review_decision: "CHANGES_REQUESTED",
        synced_at: Store.now()
      })

    jobs = Repo.aggregate(Oban.Job, :count)

    recommendation = Minions.Workflow.Recommendations.all()[item.id]
    assert recommendation.review_check_recommended
    assert recommendation.text =~ "Re-evaluate feedback with a PR health check"
    assert recommendation.target == nil
    assert Store.get(WorkItem, item.id).status == item.status
    assert Repo.aggregate(Oban.Job, :count) == jobs

    Store.update(pr, %{review_decision: "APPROVED"})
    refute Minions.Workflow.Recommendations.all()[item.id].review_check_recommended
    Store.update(pr, %{review_decision: "CHANGES_REQUESTED", error: "Sync failed"})
    refute Minions.Workflow.Recommendations.all()[item.id].review_check_recommended
    Store.update(pr, %{error: nil})
    Store.update(report, %{review_check_actionable: true})
    refute Minions.Workflow.Recommendations.all()[item.id].review_check_recommended
  end

  test "status transitions accept omitted or blank reasons and still record history", %{
    item: item,
    directory: directory
  } do
    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "optional-reason@example.test"})
    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    assert {:ok, _} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :transition,
               %{work_item_id: item.id, expected_status: "new", target: "in_development"},
               actor: actor
             )
             |> Ash.run_action()

    assert {:ok, _} =
             Minions.Workflow.Commands
             |> Ash.ActionInput.for_action(
               :transition,
               %{
                 work_item_id: item.id,
                 expected_status: "in_development",
                 target: "awaiting_testing",
                 rationale: ""
               },
               actor: actor
             )
             |> Ash.run_action()

    events = Store.all(Event)
    assert length(events) == 2
    assert Enum.all?(events, &(&1.actor == actor.id))
    assert Enum.any?(events, &(&1.previous_status == "new" && &1.new_status == "in_development"))
    assert Store.get(WorkItem, item.id).status == "awaiting_testing"
  end

  test "manual status history records actor and reason, survives release, and rejects stale changes",
       %{item: item, directory: directory} do
    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "history@example.test"})
    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    args = %{
      work_item_id: item.id,
      expected_status: "new",
      target: "in_development",
      rationale: "Work started outside the dashboard"
    }

    assert {:ok, _} = Actions.run(:transition, args, actor)
    [event] = Store.all(Event)
    assert event.previous_status == "new"
    assert event.new_status == "in_development"
    assert event.actor == actor.id
    assert event.rationale == args.rationale
    assert {:error, %{code: "stale_status"}} = Actions.run(:transition, args, actor)
    assert length(Store.all(Event)) == 1
    assert {:ok, _} = Actions.run(:release_directory, %{work_item_id: item.id}, actor)
    assert Store.get(Event, event.id).rationale == args.rationale
    assert length(Store.all(Event)) == 2
    assert Store.get(WorkItem, item.id).status == "in_development"
  end

  test "QA before review passes into review readiness without granting approval", %{item: item} do
    for start <- ["in_development", "awaiting_testing"] do
      Store.update(Store.get(WorkItem, item.id), %{status: start, testing: "not_run"})

      assert {:ok, _} =
               Actions.run(:transition, %{
                 work_item_id: item.id,
                 expected_status: start,
                 target: "ready_for_qa"
               })

      queued = Store.get(WorkItem, item.id)
      assert queued.qa_resume_status == "ready_for_review"
      assert queued.testing == "pending"

      assert {:ok, _} =
               Actions.run(:transition, %{
                 work_item_id: item.id,
                 expected_status: "ready_for_qa",
                 target: "in_qa"
               })

      recommendation = Minions.Workflow.Recommendations.all()[item.id]
      assert recommendation.target == "ready_for_review"
      assert "approved" in recommendation.allowed

      assert {:ok, _} =
               Actions.run(:transition, %{
                 work_item_id: item.id,
                 expected_status: "in_qa",
                 target: "ready_for_review"
               })

      passed = Store.get(WorkItem, item.id)
      assert passed.status == "ready_for_review"
      assert passed.testing == "passed"
      assert passed.qa_resume_status == nil
    end
  end

  test "QA preserves its review or approval stage instead of granting a different one", %{
    item: item
  } do
    for start <- [
          "ready_for_review",
          "awaiting_reviews",
          "reviews_returned",
          "addressing_reviews",
          "awaiting_human_approval",
          "approved"
        ] do
      Store.update(Store.get(WorkItem, item.id), %{status: start, testing: "passed"})

      assert {:ok, _} =
               Actions.run(:transition, %{
                 work_item_id: item.id,
                 expected_status: start,
                 target: "ready_for_qa"
               })

      assert {:ok, _} =
               Actions.run(:transition, %{
                 work_item_id: item.id,
                 expected_status: "ready_for_qa",
                 target: "in_qa"
               })

      recommendation = Minions.Workflow.Recommendations.all()[item.id]
      assert recommendation.target == start
      assert "approved" in recommendation.allowed

      assert {:ok, _} =
               Actions.run(:transition, %{
                 work_item_id: item.id,
                 expected_status: "in_qa",
                 target: start
               })

      passed = Store.get(WorkItem, item.id)
      assert passed.status == start
      assert passed.testing == "passed"
      assert passed.qa_resume_status == nil
    end
  end

  test "failed QA returns to development and records its reason", %{item: item} do
    Store.update(item, %{status: "approved", testing: "passed"})

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "approved",
               target: "ready_for_qa"
             })

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "ready_for_qa",
               target: "in_qa"
             })

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "in_qa",
               target: "in_development",
               rationale: "QA found a regression"
             })

    failed = Store.get(WorkItem, item.id)
    assert failed.testing == "failed"
    assert failed.qa_resume_status == nil

    assert Enum.any?(
             Store.all(Event),
             &(&1.previous_status == "in_qa" && &1.new_status == "in_development" &&
                 &1.rationale == "QA found a regression")
           )
  end

  test "removed waiting-for-approval status cannot be selected", %{item: item} do
    Store.update(item, %{status: "reviews_returned", testing: "passed"})

    assert {:error, %{code: "invalid_transition"}} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "reviews_returned",
               target: "waiting_for_approval"
             })

    assert Store.get(WorkItem, item.id).status == "reviews_returned"
    refute "waiting_for_approval" in Minions.Workflow.Recommendations.all()[item.id].allowed
    assert Store.all(Event) == []
  end

  test "legacy QA return stages normalize to awaiting human approval", %{item: item} do
    Store.update(item, %{
      status: "in_qa",
      testing: "pending",
      qa_resume_status: "waiting_for_approval"
    })

    recommendation = Minions.Workflow.Recommendations.all()[item.id]
    assert recommendation.target == "awaiting_human_approval"
    assert "approved" in recommendation.allowed

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "in_qa",
               target: "awaiting_human_approval"
             })

    assert Store.get(WorkItem, item.id).status == "awaiting_human_approval"
  end

  test "a testing failure is manual, audited, and requires the expected status", %{item: item} do
    Store.update(item, %{status: "awaiting_testing"})

    assert {:error, %{code: "stale_status"}} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "new",
               target: "in_development",
               rationale: "Test failed"
             })

    assert {:ok, %{}} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "awaiting_testing",
               target: "in_development",
               rationale: "The save operation fails"
             })

    updated = Store.get(WorkItem, item.id)
    assert updated.status == "in_development"
    assert updated.testing == "failed"
    assert [%{rationale: "The save operation fails", source: "manual"}] = Store.all(Event)
  end

  test "GitHub merge observations do not transition work or release reservations", %{
    item: item,
    directory: directory
  } do
    reservation = Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    data = %{
      "number" => 42,
      "url" => "https://github.com/example/app/pull/42",
      "title" => "Ship the merge",
      "state" => "MERGED",
      "headRefName" => "PROJ-960",
      "headRefOid" => "abc",
      "reviews" => [],
      "mergedAt" => DateTime.to_iso8601(DateTime.utc_now())
    }

    Minions.Integrations.GitHub.observe(item.id, data)
    Minions.Integrations.GitHub.observe(item.id, data)

    assert Store.find(Minions.Workflow.PullRequest, work_item_id: item.id).title ==
             "Ship the merge"

    assert Store.get(WorkItem, item.id).status == "new"
    assert Store.get(Reservation, reservation.id).released_at == nil
    assert length(Store.all(Event)) == 1
    assert Minions.Workflow.Recommendations.all()[item.id].target == "merged"

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "new",
               target: "merged",
               rationale: "Confirmed merged PR"
             })

    assert Store.get(Reservation, reservation.id).released_at == nil
  end

  test "helper text has no side effects and includes the ticket title", %{
    item: item,
    directory: directory
  } do
    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    assert {:ok, %{text: text}} = Actions.run(:development_helper, %{work_item_id: item.id})
    assert text =~ "PROJ-960: Keep the full title visible"
    assert Store.get(WorkItem, item.id).status == "new"
    assert Store.all(Event) == []
  end

  test "awaiting review is directly selectable without reviewer names or reused approvals", %{
    item: item
  } do
    Store.update(item, %{status: "ready_for_review", testing: "passed"})

    Store.create(ReviewCycle, %{
      work_item_id: item.id,
      sequence: 1,
      expected_reviewers: ["alice"],
      manual_reviews: %{"alice" => %{"decision" => "APPROVED"}},
      completed_at: DateTime.utc_now()
    })

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "ready_for_review",
               target: "awaiting_reviews"
             })

    assert Store.get(WorkItem, item.id).status == "awaiting_reviews"
    cycle = Actions.current_cycle(item.id)
    assert cycle.sequence == 2
    assert cycle.expected_reviewers == []
    recommendation = Minions.Workflow.Recommendations.all()[item.id]
    refute recommendation.all_reviews_returned
    refute recommendation.all_approved
    assert recommendation.target == nil

    assert {:ok, %{id: id}} =
             Actions.run(:request_reviews, %{work_item_id: item.id, reviewers: ["bob"]})

    assert id == cycle.id
    assert Actions.current_cycle(item.id).inserted_at == cycle.inserted_at
    assert Actions.current_cycle(item.id).expected_reviewers == ["bob"]
    assert length(Store.all(ReviewCycle)) == 2

    assert {:error, %{code: "reviewers_registered"}} =
             Actions.run(:request_reviews, %{work_item_id: item.id, reviewers: ["carol"]})
  end

  test "QA returning to awaiting review preserves the same review round", %{item: item} do
    Store.update(item, %{status: "ready_for_review", testing: "passed"})

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "ready_for_review",
               target: "awaiting_reviews"
             })

    cycle = Actions.current_cycle(item.id)

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "awaiting_reviews",
               target: "ready_for_qa"
             })

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "ready_for_qa",
               target: "in_qa"
             })

    assert {:ok, _} =
             Actions.run(:transition, %{
               work_item_id: item.id,
               expected_status: "in_qa",
               target: "awaiting_reviews"
             })

    assert Actions.current_cycle(item.id).id == cycle.id
    assert length(Store.all(ReviewCycle)) == 1
    refute Minions.Workflow.Recommendations.all()[item.id].all_reviews_returned
  end

  test "review rounds preserve history and one response does not complete all reviews", %{
    item: item
  } do
    Store.update(item, %{status: "ready_for_review"})

    assert {:ok, %{id: cycle_id}} =
             Actions.run(:request_reviews, %{work_item_id: item.id, reviewers: ["alice", "bob"]})

    assert {:ok, _} =
             Actions.run(:record_review, %{
               cycle_id: cycle_id,
               reviewer: "alice",
               decision: "APPROVED",
               rationale: "Reviewed externally"
             })

    refute Minions.Workflow.Recommendations.all()[item.id].all_reviews_returned
    assert Store.get(WorkItem, item.id).status == "awaiting_reviews"
    Store.update(Store.get(WorkItem, item.id), %{status: "ready_for_review"})

    assert {:ok, _} =
             Actions.run(:request_reviews, %{work_item_id: item.id, reviewers: ["alice"]})

    assert Enum.sort(Enum.map(Store.all(ReviewCycle), & &1.sequence)) == [1, 2]
  end

  test "database rejects a second active reservation on a directory", %{
    item: item,
    directory: directory,
    repo: repo
  } do
    ticket2 =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "PROJ-961",
        title: "Second"
      })

    other = Store.create(WorkItem, %{ticket_id: ticket2.id, repository_id: repo.id})
    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    assert_raise Ash.Error.Invalid, fn ->
      Store.create(Reservation, %{work_item_id: other.id, directory_id: directory.id})
    end
  end

  test "database rejects two active directories for a ticket-repository pair", %{
    item: item,
    directory: directory,
    repo: repo
  } do
    other =
      Store.create(WorkingDirectory, %{
        path: "/tmp/other-checkout",
        kind: "clone",
        repository_id: repo.id
      })

    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    assert_raise Ash.Error.Invalid, fn ->
      Store.create(Reservation, %{work_item_id: item.id, directory_id: other.id})
    end
  end

  test "comments belong to one reservation and survive release without carrying into the next", %{
    item: item,
    directory: directory
  } do
    actor = Ash.Seed.seed!(Minions.Accounts.User, %{email: "comments@example.test"})
    first = Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})

    save = fn reservation_id, comment ->
      Minions.Workflow.Commands
      |> Ash.ActionInput.for_action(
        :update_reservation_comment,
        %{reservation_id: reservation_id, comment: comment},
        actor: actor
      )
      |> Ash.run_action()
    end

    assert {:ok, _} = save.(first.id, "Test the save flow\nThen request review")
    assert Store.get(Reservation, first.id).comment == "Test the save flow\nThen request review"
    assert {:ok, _} = save.(first.id, "Updated next step")
    assert Store.get(Reservation, first.id).comment == "Updated next step"
    assert {:ok, _} = save.(first.id, nil)
    assert Store.get(Reservation, first.id).comment == nil
    assert {:error, _} = save.(first.id, String.duplicate("x", 5001))
    assert {:ok, _} = save.(first.id, "Keep this with the old reservation")
    assert {:ok, _} = Actions.run(:release_directory, %{work_item_id: item.id}, actor)

    second = Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    assert second.comment == nil

    assert {:error, %{code: "reservation_released"}} =
             Actions.run(:update_reservation_comment, %{
               reservation_id: first.id,
               comment: "Stale edit"
             })

    assert Store.get(Reservation, first.id).comment == "Keep this with the old reservation"
    assert Store.get(Reservation, second.id).comment == nil
    assert Store.get(WorkItem, item.id).status == "new"
  end

  test "release retains history and allows reassignment", %{item: item, directory: directory} do
    first = Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    assert {:ok, _} = Actions.run(:release_directory, %{work_item_id: item.id})
    Store.create(Reservation, %{work_item_id: item.id, directory_id: directory.id})
    assert Store.get(Reservation, first.id).released_at
    assert length(Store.all(Reservation)) == 2
  end

  test "Linear secrets are encrypted in PostgreSQL and decrypt through AshCloak" do
    Minions.Integrations.Linear.configure("test-client", "sensitive-test-value")
    assert Store.find(Credential, name: "linear").client_secret == "sensitive-test-value"

    %{rows: [[encrypted]]} =
      Minions.Repo.query!("SELECT encrypted_client_secret FROM credentials WHERE name = 'linear'")

    assert is_binary(encrypted)
    refute :binary.match(encrypted, "sensitive-test-value") != :nomatch
  end
end
