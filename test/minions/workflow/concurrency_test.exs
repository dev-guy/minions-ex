defmodule Minions.ReservationConcurrencyTest do
  use ExUnit.Case, async: false
  alias Minions.Workflow.{Store, Ticket, Repository, WorkItem, WorkingDirectory}

  test "two independent database connections cannot reserve one checkout" do
    suffix = Ash.UUID.generate()

    fixture =
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Minions.Repo, fn ->
        repository =
          Store.create(Repository, %{
            name: "race/#{suffix}",
            remote: "https://github.com/race/#{suffix}.git"
          })

        directory =
          Store.create(WorkingDirectory, %{
            repository_id: repository.id,
            path: "/tmp/#{suffix}",
            kind: "clone"
          })

        tickets =
          for n <- 1..2,
              do:
                Store.create(Ticket, %{
                  linear_id: "#{suffix}-#{n}",
                  identifier: "RACE-#{suffix}-#{n}",
                  title: "Concurrent reservation"
                })

        items =
          Enum.map(
            tickets,
            &Store.create(WorkItem, %{ticket_id: &1.id, repository_id: repository.id})
          )

        %{repository: repository, directory: directory, tickets: tickets, items: items}
      end)

    on_exit(fn ->
      Ecto.Adapters.SQL.Sandbox.unboxed_run(Minions.Repo, fn ->
        Minions.Repo.query!("DELETE FROM reservations WHERE directory_id = $1::text::uuid", [
          fixture.directory.id
        ])

        Enum.each(fixture.items, &Ash.destroy!/1)
        Enum.each(fixture.tickets, &Ash.destroy!/1)
        Ash.destroy!(fixture.directory)
        Ash.destroy!(fixture.repository)
      end)
    end)

    supervisor = start_supervised!(Task.Supervisor)
    parent = self()

    tasks =
      Enum.map(fixture.items, fn item ->
        Task.Supervisor.async_nolink(supervisor, fn ->
          Ecto.Adapters.SQL.Sandbox.unboxed_run(Minions.Repo, fn ->
            send(parent, {:ready, self()})

            receive do
              :insert ->
                Minions.Repo.query(
                  "INSERT INTO reservations (work_item_id, directory_id) VALUES ($1::text::uuid, $2::text::uuid)",
                  [item.id, fixture.directory.id]
                )
            end
          end)
        end)
      end)

    for _ <- tasks do
      assert_receive {:ready, _pid}, 5_000
    end

    Enum.each(tasks, &send(&1.pid, :insert))
    results = Enum.map(tasks, &Task.await(&1, 5_000))
    assert Enum.count(results, &match?({:ok, _}, &1)) == 1

    assert Enum.count(
             results,
             &match?({:error, %Postgrex.Error{postgres: %{code: :unique_violation}}}, &1)
           ) == 1
  end
end
