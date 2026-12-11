import React, { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

export const statusLabels: Record<string, string> = {
  new: "New",
  ready: "Ready",
  in_development: "In development",
  awaiting_testing: "Awaiting testing",
  ready_for_review: "Ready for review",
  awaiting_reviews: "Awaiting review",
  reviews_returned: "Reviews returned",
  addressing_reviews: "Addressing reviews",
  awaiting_human_approval: "Awaiting human approval",
  approved: "Approved",
  ready_for_qa: "Ready for QA",
  in_qa: "In QA",
  merged: "Merged",
  done: "Done",
};

// The work item's status as a chip-styled select that changes it in place.
// Its query sits under "dashboard" so Workspace refreshes and this stay in step.
export function WorkItemStatusSelect({ workItemId }: { workItemId: string }) {
  const cache = useQueryClient();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const item = useQuery({
    queryKey: ["dashboard", "work-item-status", workItemId],
    queryFn: async () => {
      const items = (await unwrap(
        rpc.listWorkItems({
          headers: headers(),
          fields: ["id", "status"],
          filter: { id: { eq: workItemId } },
        }),
      )) as { id: string; status: string }[];
      return items[0] ?? null;
    },
  });
  const status = item.data?.status;
  if (!status) return null;
  async function change(target: string) {
    if (!status || target === status) return;
    setBusy(true);
    setError("");
    try {
      await unwrap(
        rpc.transition({
          headers: headers(),
          input: { workItemId, expectedStatus: status, target },
        }),
      );
      await cache.invalidateQueries({ queryKey: ["dashboard"] });
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not change the status.");
    } finally {
      setBusy(false);
    }
  }
  return (
    <span className="work-item-status-control">
      <select
        id={`work-item-status-${workItemId}`}
        className="badge workflow-status-chip work-item-status-select"
        data-status={status}
        aria-label="Work item status"
        title="Change the work item status"
        value={status}
        disabled={busy}
        aria-busy={busy}
        onChange={(event) => void change(event.target.value)}
      >
        {Object.entries(statusLabels).map(([value, label]) => (
          <option key={value} value={value}>
            {label}
          </option>
        ))}
      </select>
      {error && (
        <span className="agent-error" role="alert">
          {error}
        </span>
      )}
    </span>
  );
}
