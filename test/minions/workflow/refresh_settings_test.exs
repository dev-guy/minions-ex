defmodule Minions.RefreshSettingsTest do
  use Minions.DataCase, async: false

  alias Minions.Integrations.{RefreshScheduler, SyncWorker}
  alias Minions.Workflow.{Commands, RefreshSettings}

  test "settings default to existing intervals and saves replace the singleton" do
    assert RefreshSettings.current() == %{
             git_active_seconds: 30,
             git_idle_seconds: 60,
             github_minutes: 5,
             ticket_minutes: 15,
             directory_scan_minutes: 60,
             harness_usage_minutes: 120
           }

    values = %{
      git_active_seconds: 15,
      git_idle_seconds: 90,
      github_minutes: 3,
      ticket_minutes: 15,
      directory_scan_minutes: 10,
      harness_usage_minutes: 30
    }

    assert {:ok, ^values} = RefreshSettings.save(values)
    assert RefreshSettings.current() == values
    updated = %{values | github_minutes: 7}
    assert {:ok, ^updated} = RefreshSettings.save(updated)
    assert RefreshSettings.current() == updated
    assert [_] = Ash.read!(RefreshSettings)
  end

  test "invalid intervals are rejected without replacing saved values" do
    saved = RefreshSettings.current()
    assert {:ok, _} = RefreshSettings.save(saved)

    for {field, invalid} <- [
          git_active_seconds: 9,
          git_active_seconds: 3601,
          git_idle_seconds: 0,
          git_idle_seconds: nil,
          ticket_minutes: 0,
          ticket_minutes: 1441,
          ticket_minutes: nil,
          github_minutes: 0,
          github_minutes: 1441,
          directory_scan_minutes: -1,
          directory_scan_minutes: 1.5,
          harness_usage_minutes: 4,
          harness_usage_minutes: 1441
        ] do
      assert {:error, _} = RefreshSettings.save(Map.put(saved, field, invalid))
      assert RefreshSettings.current() == saved
    end
  end

  test "settings actions require sign-in and persist validated intervals" do
    values = RefreshSettings.current()

    assert {:error, %Ash.Error.Forbidden{}} =
             Commands
             |> Ash.ActionInput.for_action(:update_refresh_settings, values)
             |> Ash.run_action()

    user = Ash.Seed.seed!(Minions.Accounts.User, %{email: "refresh@example.test"})

    assert {:ok, ^values} =
             Commands
             |> Ash.ActionInput.for_action(:update_refresh_settings, values, actor: user)
             |> Ash.run_action()

    assert {:ok, ^values} =
             Commands
             |> Ash.ActionInput.for_action(:refresh_settings, %{}, actor: user)
             |> Ash.run_action()
  end

  test "default GitHub refresh becomes due at five minutes" do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    assert :ok = RefreshScheduler.enqueue_due(now)

    from(job in Oban.Job)
    |> Repo.update_all(set: [state: "completed", inserted_at: now])

    assert :ok = RefreshScheduler.enqueue_due(DateTime.add(now, 299))

    assert Repo.aggregate(
             from(job in Oban.Job, where: job.args == ^%{"kind" => "github"}),
             :count
           ) == 1

    assert :ok = RefreshScheduler.enqueue_due(DateTime.add(now, 300))

    assert Repo.aggregate(
             from(job in Oban.Job, where: job.args == ^%{"kind" => "github"}),
             :count
           ) == 2
  end

  test "scheduler enqueues initial jobs once and respects each saved interval" do
    now = DateTime.utc_now()
    assert :ok = RefreshScheduler.enqueue_due(now)
    assert Repo.aggregate(Oban.Job, :count) == 4
    assert :ok = RefreshScheduler.enqueue_due(now)
    assert Repo.aggregate(Oban.Job, :count) == 4

    from(job in Oban.Job)
    |> Repo.update_all(set: [state: "completed", inserted_at: DateTime.add(now, -120)])

    assert {:ok, _} = RefreshSettings.save(%{github_minutes: 3, directory_scan_minutes: 1})
    assert :ok = RefreshScheduler.enqueue_due(now)
    jobs = Repo.all(from(job in Oban.Job, where: job.state == "available", order_by: job.queue))
    assert Enum.map(jobs, & &1.queue) == ["directory_scans", "ticket_sync"]

    assert Enum.map(jobs, & &1.args) == [
             %{"kind" => "directories"},
             %{"kind" => "tracked_tickets"}
           ]

    # The next tick reads new settings rather than retaining a boot-time schedule.
    assert {:ok, _} = RefreshSettings.save(%{github_minutes: 1, directory_scan_minutes: 10})
    assert :ok = RefreshScheduler.enqueue_due(now)
    jobs = Repo.all(from(job in Oban.Job, where: job.state == "available", order_by: job.queue))
    assert Enum.map(jobs, & &1.queue) == ["directory_scans", "github_sync", "ticket_sync"]
    assert Enum.all?(jobs, &(&1.worker == Oban.Worker.to_string(SyncWorker)))
  end

  test "scheduled jobs do nothing while no signed-in user is active" do
    now = System.system_time(:second)
    Minions.Activity.touch(now - 6 * 60)
    on_exit(fn -> Minions.Activity.touch(0) end)

    refute Minions.Activity.recent?(now)
    assert :ok = RefreshScheduler.perform(%Oban.Job{})
    assert :ok = Minions.Integrations.ReviewRecheckWorker.perform(%Oban.Job{})
    assert Repo.aggregate(Oban.Job, :count) == 0

    Minions.Activity.touch()
    assert :ok = RefreshScheduler.perform(%Oban.Job{})
    assert Repo.aggregate(Oban.Job, :count) == 4
  end

  test "harness usage is checked every two hours by default, in its own queue" do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    assert :ok = RefreshScheduler.enqueue_due(now)
    usage = from(job in Oban.Job, where: job.args == ^%{"kind" => "harness_usage"})
    assert [%{queue: "harness_usage"}] = Repo.all(usage)

    from(job in Oban.Job)
    |> Repo.update_all(set: [state: "completed", inserted_at: now])

    assert :ok = RefreshScheduler.enqueue_due(DateTime.add(now, 2 * 3600 - 1))
    assert Repo.aggregate(usage, :count) == 1
    assert :ok = RefreshScheduler.enqueue_due(DateTime.add(now, 2 * 3600))
    assert Repo.aggregate(usage, :count) == 2
  end

  test "one pending sync per kind, however long ago it was queued" do
    assert {:ok, first} = Oban.insert(SyncWorker.new(%{kind: "github"}))
    Repo.update_all(Oban.Job, set: [inserted_at: DateTime.add(DateTime.utc_now(), -3600)])
    assert {:ok, second} = Oban.insert(SyncWorker.new(%{kind: "github"}))
    assert second.conflict? and second.id == first.id
  end
end
