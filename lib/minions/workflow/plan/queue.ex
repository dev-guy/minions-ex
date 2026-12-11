defmodule Minions.Workflow.Plan.Queue do
  @moduledoc """
  Each entry's ticket, the work items on it (primary and additional links), and
  whether it's ready. Ready is advisory: it reserves nothing and starts nothing.
  Production evidence isn't connected, so a merged work item or a prerequisite
  never counts as shipped.
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias Minions.Workflow.Plan.{QueueRow, QueueWorkItem}
  alias Minions.Workflow.Ticket

  @impl true
  def load(_query, _opts, _context), do: [:entries]

  @impl true
  def calculate(plans, _opts, context) do
    tickets =
      plans |> Enum.flat_map(& &1.entries) |> Enum.map(& &1.ticket_id) |> load_tickets(context)

    Enum.map(plans, fn plan ->
      Enum.map(plan.entries, &row(Map.get(tickets, &1.ticket_id), &1))
    end)
  end

  defp load_tickets([], _context), do: %{}

  defp load_tickets(ids, context) do
    Ticket
    |> Ash.Query.filter(id in ^Enum.uniq(ids))
    |> Ash.Query.load(
      work_items: [:repository, :active_reservation],
      additional_work_items: [:repository, :active_reservation]
    )
    |> Ash.read!(Ash.Context.to_opts(context))
    |> Map.new(&{&1.id, &1})
  end

  defp row(nil, entry),
    do: base(entry, %{identifier: nil, title: nil, url: nil}, :waiting, "ticket_missing", [])

  defp row(ticket, entry) do
    items =
      (ticket.work_items ++ ticket.additional_work_items)
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(&{&1.repository.name, &1.id})
      |> Enum.map(&work_item/1)

    {state, reason} = readiness(ticket.archived, entry.depends_on, items)
    base(entry, ticket, state, reason, items)
  end

  defp base(entry, ticket, state, reason, items) do
    %QueueRow{
      ticket_id: entry.ticket_id,
      identifier: ticket.identifier,
      title: ticket.title,
      url: ticket.url,
      depends_on: entry.depends_on,
      state: state,
      reason: reason,
      work_items: items
    }
  end

  defp readiness(true, _deps, _items), do: {:waiting, "ticket_archived"}
  defp readiness(false, [_ | _], _items), do: {:waiting, "dependency_unverified"}
  defp readiness(false, [], []), do: {:ready, "choose_checkout"}

  defp readiness(false, [], items) do
    cond do
      Enum.all?(items, &(&1.status == "done")) -> {:done, "work_done"}
      Enum.all?(items, &(&1.status in ["merged", "done"])) -> {:waiting, "production_unverified"}
      Enum.any?(items, &(&1.next_step != nil)) -> {:ready, "work_item_ready"}
      Enum.any?(items, &(&1.status == "awaiting_human_approval")) -> {:waiting, "human_approval"}
      Enum.any?(items, &(&1.status == "awaiting_reviews")) -> {:waiting, "review_pending"}
      Enum.any?(items, &(&1.status in ["ready_for_qa", "in_qa"])) -> {:waiting, "qa_pending"}
      true -> {:waiting, "work_item_in_progress"}
    end
  end

  defp work_item(item) do
    %QueueWorkItem{
      id: item.id,
      repository: item.repository.name,
      branch: item.branch,
      status: item.status,
      next_step: next_step(item.status, item.testing),
      checkout_id: item.active_reservation && item.active_reservation.checkout_id
    }
  end

  defp next_step(status, _) when status in ["new", "ready"], do: "prepare_implementation"
  defp next_step("awaiting_testing", _), do: "verify"
  defp next_step("ready_for_review", "passed"), do: "request_review"
  defp next_step("reviews_returned", _), do: "triage_review"
  defp next_step(_, _), do: nil
end
