defmodule Minions.TicketPaginationTest do
  use Minions.DataCase, async: false
  alias Minions.Workflow.{Ticket, WorkItem, Repository, Store}

  test "pages are bounded, ordered and counted; filters run before pagination" do
    tickets =
      for n <- 1..31 do
        Store.create(Ticket, %{
          linear_id: Ash.UUID.generate(),
          identifier: "TEST-#{String.pad_leading(to_string(n), 3, "0")}",
          title: if(n == 31, do: "Needle", else: "Ticket"),
          description: if(n == 30, do: "Has a haystack")
        })
      end

    first = page(%{}, 0)
    second = page(%{}, 25)
    assert length(first.results) == 25
    assert first.count == 31
    assert first.more?
    assert length(second.results) == 6
    refute second.more?
    assert Enum.map(first.results ++ second.results, & &1.id) == Enum.map(tickets, & &1.id)
    assert %{count: 1, results: [found]} = page(%{search: "nEEdle"}, 0)
    assert found.id == List.last(tickets).id
    assert %{count: 1, results: [described]} = page(%{search: "HAYSTACK"}, 0)
    assert described.id == Enum.at(tickets, 29).id
    assert %{count: 0} = page(%{search: "test-031"}, 0)
    assert %{count: 1, results: [by_id]} = page(%{identifier: "test-031"}, 0)
    assert by_id.id == found.id
    assert %{count: 0} = page(%{identifier: "needle"}, 0)
    assert %{count: 1} = page(%{identifier: "TEST-031", search: "needle"}, 0)
    assert %{count: 0, results: []} = page(%{search: "absent"}, 0)

    repo =
      Store.create(Repository, %{
        name: "example/app",
        remote: "https://github.com/example/app.git"
      })

    item =
      Store.create(WorkItem, %{
        ticket_id: found.id,
        repository_id: repo.id,
        status: "in_development"
      })

    assert %{count: 1, results: [filtered]} = page(%{workflow_status: "in_development"}, 0)
    assert filtered.id == found.id
    assert %{count: 0} = page(%{search: "absent", workflow_status: "in_development"}, 0)

    for status <- ["ready_for_qa", "in_qa"] do
      Store.update(Store.get(WorkItem, item.id), %{status: status})
      assert %{count: 1, results: [qa_ticket]} = page(%{workflow_status: status}, 0)
      assert qa_ticket.id == found.id
    end
  end

  test "ticket columns sort across pages with missing values last" do
    tickets =
      for n <- 1..28 do
        Store.create(Ticket, %{
          linear_id: Ash.UUID.generate(),
          identifier: "COL-#{String.pad_leading(to_string(n), 3, "0")}",
          title: "Title #{String.pad_leading(to_string(29 - n), 3, "0")}",
          linear_status: if(n == 28, do: nil, else: "State #{rem(n, 3)}"),
          cycle: if(n == 28, do: nil, else: "Cycle #{rem(n, 3)}"),
          assignee: if(n == 28, do: nil, else: "Person #{rem(n, 4)}"),
          linear_created_at:
            if(n == 28, do: nil, else: DateTime.add(~U[2026-01-01 00:00:00Z], n, :day))
        })
      end

    for field <- [:identifier, :title, :linear_status, :assignee, :linear_created_at, :cycle],
        direction <- ["asc", "desc"] do
      args = %{sort: [if(direction == "desc", do: "-", else: "") <> to_string(field)]}
      actual = page(args, 0).results ++ page(args, 25).results
      present = Enum.reject(tickets, &is_nil(Map.fetch!(&1, field)))
      missing = Enum.filter(tickets, &is_nil(Map.fetch!(&1, field)))

      sorter =
        if field == :linear_created_at,
          do: {if(direction == "asc", do: :asc, else: :desc), DateTime},
          else: if(direction == "asc", do: :asc, else: :desc)

      expected = Enum.sort_by(present, &Map.fetch!(&1, field), sorter) ++ missing
      assert Enum.map(actual, & &1.id) == Enum.map(expected, & &1.id)
    end
  end

  test "multiple sort columns apply in order across pages" do
    tickets =
      for n <- 1..30 do
        Store.create(Ticket, %{
          linear_id: Ash.UUID.generate(),
          identifier: "MULTI-#{String.pad_leading(to_string(n), 3, "0")}",
          title: "Ticket",
          linear_status: "State #{rem(n, 3)}",
          assignee: "Person #{rem(n, 4)}"
        })
      end

    args = %{sort: ["linear_status", "-assignee"]}
    actual = page(args, 0).results ++ page(args, 25).results

    expected =
      Enum.sort_by(tickets, &{&1.linear_status, &1.assignee, &1.identifier}, fn
        {status, assignee, id}, {status, other, other_id} ->
          assignee > other or (assignee == other and id <= other_id)

        {status, _, _}, {other, _, _} ->
          status <= other
      end)

    assert Enum.map(actual, & &1.id) == Enum.map(expected, & &1.id)

    assert_raise Ash.Error.Invalid, fn -> page(%{sort: ["secret"]}, 0) end
  end

  test "archived sorts across pages, then by identifier" do
    tickets =
      for n <- 1..28 do
        Store.create(Ticket, %{
          linear_id: Ash.UUID.generate(),
          identifier: "ARCH-#{String.pad_leading(to_string(n), 3, "0")}",
          title: "Ticket",
          archived: rem(n, 3) == 0
        })
      end

    for {sort, archived_first?} <- [{"archived", false}, {"-archived", true}] do
      actual = page(%{sort: [sort]}, 0).results ++ page(%{sort: [sort]}, 25).results
      {archived, active} = Enum.split_with(tickets, & &1.archived)
      expected = if archived_first?, do: archived ++ active, else: active ++ archived
      assert Enum.map(actual, & &1.id) == Enum.map(expected, & &1.id)
    end
  end

  test "Linear status and archive filters combine before pagination and archives can be undone" do
    for n <- 1..30 do
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "FILTER-#{n}",
        title: "Ticket",
        linear_status: if(n == 30, do: "Done", else: "Todo"),
        archived: n > 25
      })
    end

    assert %{count: 30} = page(%{}, 0)
    assert %{count: 30} = page(%{sort: [], linear_status: ""}, 0)
    assert %{count: 25} = page(%{archived: false}, 0)
    assert %{count: 5} = page(%{archived: true}, 0)
    assert %{count: 4} = page(%{archived: true, linear_status: "Todo"}, 0)
    assert %{count: 0} = page(%{archived: false, linear_status: "Done"}, 0)
    assert %{count: 1, results: [ticket]} = page(%{archived: true, linear_status: "Done"}, 0)
    ticket |> Ash.Changeset.for_update(:set_archived, %{archived: false}) |> Ash.update!()
    assert %{count: 1} = page(%{archived: false, linear_status: "Done"}, 0)
    statuses = Ticket |> Ash.Query.for_read(:status_options) |> Ash.read!()
    assert Enum.map(statuses, & &1.linear_status) == ["Done", "Todo"]
  end

  test "cycle filters include all pages, combine with other filters and offer distinct options" do
    for n <- 1..31 do
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "CYCLE-#{n}",
        title: "Ticket",
        cycle: if(n == 31, do: nil, else: if(n == 30, do: "Release", else: "Cycle 15")),
        linear_status: "Todo",
        archived: n == 30
      })
    end

    assert %{count: 31} = page(%{cycle: ""}, 0)
    assert %{count: 29, more?: true} = page(%{cycle: "Cycle 15"}, 0)
    assert %{results: remaining} = page(%{cycle: "Cycle 15"}, 25)
    assert length(remaining) == 4
    assert %{count: 1} = page(%{cycle: "Release", archived: true, linear_status: "Todo"}, 0)
    assert %{count: 0} = page(%{cycle: "Release", archived: false}, 0)
    assert %{count: 1, results: [without_cycle]} = page(%{cycle: "__none__"}, 0)
    assert is_nil(without_cycle.cycle)
    assert %{count: 0} = page(%{cycle: "Unknown cycle"}, 0)
    options = Ticket |> Ash.Query.for_read(:cycle_options) |> Ash.read!()
    assert Enum.map(options, & &1.cycle) == ["Cycle 15", "Release", nil]

    team_options = Ticket |> Ash.Query.for_read(:team_cycle_options) |> Ash.read!()

    assert Enum.map(team_options, &{&1.team_key, &1.cycle}) ==
             [{"CYCLE", "Cycle 15"}, {"CYCLE", "Release"}]
  end

  test "ticket IDs sort by team key, then numerically by ticket number" do
    for identifier <- ["PROJ-1003", "GROW-7", "PROJ-999", "PROJ-12", "ODD"] do
      Store.create(Ticket, %{linear_id: Ash.UUID.generate(), identifier: identifier, title: "T"})
    end

    ids = fn args -> Enum.map(page(args, 0).results, & &1.identifier) end
    ascending = ["GROW-7", "ODD", "PROJ-12", "PROJ-999", "PROJ-1003"]
    assert ids.(%{}) == ascending
    assert ids.(%{sort: ["identifier"]}) == ascending
    assert ids.(%{sort: ["-identifier"]}) == Enum.reverse(ascending)

    ticket = Store.get(Ticket, hd(page(%{identifier: "PROJ-12"}, 0).results).id)
    assert {ticket.team_key, ticket.ticket_number} == {"PROJ", 12}
    assert %{team_key: "ODD", ticket_number: nil} = Store.find(Ticket, identifier: "ODD")

    renamed = Store.update(ticket, %{identifier: "CORE-5"})
    assert {renamed.team_key, renamed.ticket_number} == {"CORE", 5}
  end

  test "splitting identifiers" do
    alias Minions.Workflow.Ticket.SplitIdentifier
    assert SplitIdentifier.split("CORE-1234") == {"CORE", 1234}
    assert SplitIdentifier.split("A-B-12") == {"A-B", 12}
    assert SplitIdentifier.split("PLAIN") == {"PLAIN", nil}
    assert SplitIdentifier.split(nil) == {nil, nil}
  end

  defp page(args, offset) do
    Ticket
    |> Ash.Query.for_read(:list, args)
    |> Ash.read!(page: [limit: 25, offset: offset, count: true])
  end

  test "reserved-checkout sorting applies before pagination and includes additional tickets" do
    repo =
      Store.create(Repository, %{name: "sort/app", remote: "https://github.com/sort/app.git"})

    entries =
      for n <- 1..27 do
        ticket =
          Store.create(Ticket, %{
            linear_id: Ash.UUID.generate(),
            identifier: "SORT-#{String.pad_leading(to_string(n), 3, "0")}",
            title: "Ticket"
          })

        item = Store.create(WorkItem, %{ticket_id: ticket.id, repository_id: repo.id})
        name = "Dir #{String.pad_leading(to_string(28 - n), 2, "0")}"

        checkout =
          Store.create(Minions.Workflow.Checkout, %{
            repository_id: repo.id,
            path: "/tmp/#{name}/",
            title: if(n == 1, do: nil, else: name),
            kind: "clone"
          })

        reservation =
          Store.create(Minions.Workflow.Reservation, %{
            work_item_id: item.id,
            checkout_id: checkout.id,
            released_at: if(n == 2, do: DateTime.utc_now(), else: nil)
          })

        %{ticket: ticket, item: item, reservation: reservation}
      end

    additional =
      Store.create(Ticket, %{
        linear_id: Ash.UUID.generate(),
        identifier: "SORT-028",
        title: "Additional ticket"
      })

    Store.create(Minions.Workflow.WorkItemTicket, %{
      work_item_id: hd(entries).item.id,
      ticket_id: additional.id
    })

    [first, unreserved | rest] = Enum.map(entries, & &1.ticket.id)
    ascending = Enum.reverse(rest) ++ [first, additional.id, unreserved]
    descending = [first, additional.id] ++ rest ++ [unreserved]

    for {direction, expected} <- [{"asc", ascending}, {"desc", descending}] do
      sort = [if(direction == "desc", do: "-checkout", else: "checkout")]
      first_page = page(%{sort: sort}, 0)
      second_page = page(%{sort: sort}, 25)
      assert first_page.count == 28
      assert length(first_page.results) == 25
      assert length(second_page.results) == 3
      assert Enum.map(first_page.results ++ second_page.results, & &1.id) == expected
    end

    with_checkout = page(%{has_checkout: true}, 0)
    assert with_checkout.count == 27

    assert additional.id in Enum.map(
             with_checkout.results ++ page(%{has_checkout: true}, 25).results,
             & &1.id
           )

    assert %{count: 1, results: [without]} = page(%{has_checkout: false}, 0)
    assert without.id == unreserved
    assert %{count: 28} = page(%{has_checkout: nil}, 0)
    assert %{count: 0} = page(%{has_checkout: false, identifier: "SORT-028"}, 0)
  end
end
