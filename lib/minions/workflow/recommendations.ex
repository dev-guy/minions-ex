defmodule Minions.Workflow.Recommendations do
  import Minions.Workflow.Store
  alias Minions.Workflow.{WorkItem, PullRequest, Actions}

  def all do
    Map.new(all(WorkItem), fn item ->
      {item.id,
       for_item(
         item,
         find(PullRequest, work_item_id: item.id),
         Actions.current_cycle(item.id),
         Actions.active_reservation(item.id)
       )}
    end)
  end

  def for_item(item, pr, cycle, reservation) do
    decisions = decisions(pr, cycle)

    all_returned =
      cycle && cycle.expected_reviewers != [] &&
        Enum.all?(cycle.expected_reviewers, &Map.has_key?(decisions, &1))

    all_approved =
      all_returned && Enum.all?(cycle.expected_reviewers, &(decisions[&1] == "APPROVED"))

    changes = Enum.any?(decisions, fn {_, decision} -> decision == "CHANGES_REQUESTED" end)
    stale = cycle && pr && cycle.head_sha && cycle.head_sha != pr.head_sha
    recheck = review_check_recommended?(item, pr)

    {text, owner, target} =
      cond do
        item.status in ["merged", "done"] ->
          {if(reservation,
             do: "Unreserve the checkout when you are finished",
             else: "Work complete"
           ), "You", nil}

        pr && pr.state == "MERGED" ->
          {"GitHub confirms merge. Mark Merged", "You", "merged"}

        pr && pr.state == "CLOSED" ->
          {"PR closed without merging. Review and link a replacement if needed", "You", nil}

        stale ->
          {"PR has new commits. Return to development, retest, and request a new review round",
           "You", "in_development"}

        recheck ->
          {"GitHub still requests changes. Re-evaluate feedback with a PR health check before choosing the next step",
           "You", nil}

        item.status == "addressing_reviews" ->
          {"Address review feedback, then test the changes", item.owner, "awaiting_testing"}

        changes ->
          {"Review changes requested. Return to development", "You", "in_development"}

        item.status == "awaiting_reviews" && all_returned ->
          {"All expected reviewers responded. Approve Reviews Returned", "You",
           "reviews_returned"}

        item.status in ["reviews_returned", "awaiting_human_approval"] &&
          all_approved &&
            (is_nil(pr) || pr.review_decision not in ["REVIEW_REQUIRED", "CHANGES_REQUESTED"]) ->
          {"Expected approvals recorded. Assess branch requirements and approve", "You",
           "approved"}

        item.status in ["new", "ready"] && is_nil(reservation) ->
          {"Reserve a checkout", "You", nil}

        item.status in ["new", "ready"] && is_nil(item.branch) ->
          {"Prepare the ticket branch", "You", nil}

        item.status in ["new", "ready"] ->
          {"Open development instructions, then mark Development Started", item.owner,
           "in_development"}

        item.status == "in_development" ->
          {"Implement changes, then mark Implementation Complete", item.owner, "awaiting_testing"}

        item.status == "awaiting_testing" ->
          {"Test the implementation and record the outcome", "You", nil}

        item.status == "ready_for_review" ->
          {"Request review externally, then mark Awaiting review. Reviewer tracking is optional",
           "You", "awaiting_reviews"}

        item.status == "awaiting_reviews" ->
          {if(is_nil(cycle) || cycle.expected_reviewers == [],
             do: "Await external review; optionally track individual reviewers",
             else: "Wait for all expected reviews"
           ), "Reviewers", nil}

        item.status in ["reviews_returned", "awaiting_human_approval"] ->
          {"Resolve feedback or obtain outstanding approvals", "You", "awaiting_human_approval"}

        item.status == "ready_for_qa" ->
          {"Start QA when the work is ready to be tested", "QA", "in_qa"}

        item.status == "in_qa" ->
          {"Perform QA and record whether it passed or needs development changes", "QA",
           Actions.qa_completion_status(item)}

        item.status == "approved" ->
          {"Merge externally when ready, then sync GitHub", "You", nil}

        true ->
          {"Review current evidence", "You", nil}
      end

    allowed = Actions.allowed_transitions(item)

    allowed =
      if pr && pr.state == "MERGED" && item.status not in ["merged", "done"],
        do: Enum.uniq(allowed ++ ["merged"]),
        else: allowed

    %{
      text: text,
      owner: if(item.owner == "You", do: owner, else: item.owner),
      target: if(target in allowed, do: target, else: nil),
      allowed: allowed,
      review_decisions: decisions,
      all_reviews_returned: !!all_returned,
      all_approved: !!all_approved,
      review_check_recommended: recheck
    }
  end

  defp review_check_recommended?(_item, nil), do: false

  defp review_check_recommended?(item, pr) do
    report = Minions.Workflow.ReviewCheck.report(pr.url)

    is_nil(pr.error) && pr.state == "OPEN" &&
      pr.review_decision == "CHANGES_REQUESTED" && item.status not in ["merged", "done"] &&
      !is_nil(report) &&
      report.review_check_actionable == false && not is_nil(report.review_check_text) &&
      report.review_check_status != "running"
  end

  defp after_request?(submitted, requested) do
    case DateTime.from_iso8601(submitted) do
      {:ok, timestamp, _} -> DateTime.compare(timestamp, requested) != :lt
      _ -> false
    end
  end

  def decisions(_pr, nil), do: %{}

  def decisions(pr, cycle) do
    github =
      if pr do
        pr.reviews
        |> Enum.filter(fn r ->
          submitted = r["submittedAt"]
          commit = get_in(r, ["commit", "oid"])

          submitted && after_request?(submitted, cycle.inserted_at) &&
            (is_nil(cycle.head_sha) || commit == cycle.head_sha) && r["state"] != "PENDING"
        end)
        |> Enum.sort_by(& &1["submittedAt"])
        |> Map.new(fn r -> {get_in(r, ["author", "login"]), r["state"]} end)
      else
        %{}
      end

    Map.merge(
      github,
      Map.new(cycle.manual_reviews, fn {reviewer, review} -> {reviewer, review["decision"]} end)
    )
  end
end
