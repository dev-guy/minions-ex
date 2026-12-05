defmodule Minions.Integrations.SyncWorkerTest do
  use Minions.DataCase, async: false
  alias Minions.Integrations.SyncWorker

  test "job kind selects an independent queue for both atom and JSON keys" do
    for args <- [%{kind: "github"}, %{"kind" => "github"}] do
      assert Ecto.Changeset.get_field(SyncWorker.new(args), :queue) == "github_sync"
    end

    for args <- [%{kind: "directories"}, %{"kind" => "directories"}] do
      assert Ecto.Changeset.get_field(SyncWorker.new(args), :queue) == "directory_scans"
    end

    queues = Application.fetch_env!(:minions, Oban)[:queues]
    assert queues[:github_sync] == 1
    assert queues[:directory_scans] == 1
    assert queues[:review_checks] == 1
  end

  test "legacy jobs forward into dedicated queues without performing integrations" do
    for kind <- ["github", "directories"] do
      assert :ok = SyncWorker.perform(%Oban.Job{queue: "sync", args: %{"kind" => kind}})
    end

    jobs = Repo.all(Oban.Job)
    assert Enum.sort(Enum.map(jobs, & &1.queue)) == ["directory_scans", "github_sync"]
    assert Enum.all?(jobs, &(&1.state == "available" && &1.max_attempts == 5))

    assert :ok = SyncWorker.perform(%Oban.Job{queue: "sync", args: %{"kind" => "github"}})
    assert length(Repo.all(Oban.Job)) == 2
  end
end
