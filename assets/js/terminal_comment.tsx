import React, { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, loadWorkspace, rpc, unwrap, type Dashboard } from "./api";

export function TerminalComment({ directoryId }: { directoryId: string }) {
  const workspace = useQuery({
    queryKey: ["dashboard", "workspace"],
    queryFn: loadWorkspace,
    staleTime: 5_000,
  });
  const reservation = workspace.data?.reservations.find(
    (entry) => entry.directoryId === directoryId && !entry.releasedAt,
  );
  if (workspace.isError)
    return (
      <button
        className="quiet small"
        disabled
        title="Could not load the reservation comment"
      >
        Comment unavailable
      </button>
    );
  if (!reservation)
    return (
      <span
        className="disabled-control-tooltip"
        tabIndex={0}
        aria-describedby={`comment-unavailable-${directoryId}`}
        title={
          workspace.isPending
            ? "Loading reservation…"
            : "Reserve this directory to add a comment"
        }
      >
        <button type="button" className="quiet small" disabled>
          Add comment
        </button>
        <span id={`comment-unavailable-${directoryId}`} className="sr-only">
          {workspace.isPending
            ? "Loading reservation…"
            : "Reserve this directory to add a comment"}
        </span>
      </span>
    );
  return <CommentEditor key={reservation.id} reservation={reservation} />;
}

function CommentEditor({
  reservation,
}: {
  reservation: Dashboard["reservations"][number];
}) {
  const cache = useQueryClient();
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState("");
  const save = useMutation({
    mutationFn: (comment: string | null) =>
      unwrap(
        rpc.updateReservationComment({
          headers: headers(),
          input: { reservationId: reservation.id, comment },
        }),
      ),
    onSuccess: async () => {
      await cache.invalidateQueries({ queryKey: ["dashboard"] });
      setEditing(false);
    },
  });
  const id = `terminal-comment-${reservation.id}`;
  const preview = reservation.comment?.replace(/\s+/g, " ").trim();
  const open = () => {
    setDraft(reservation.comment || "");
    save.reset();
    setEditing(true);
  };
  const close = () => {
    setEditing(false);
    save.reset();
    requestAnimationFrame(() => document.getElementById(`${id}-edit`)?.focus());
  };
  return (
    <div className="terminal-comment">
      {preview ? (
        <span className="terminal-comment-line">
          <button
            id={`${id}-edit`}
            type="button"
            className="terminal-comment-edit"
            aria-label="Edit comment"
            title="Edit comment"
            aria-expanded={editing}
            onClick={() => (editing ? close() : open())}
          >
            <svg
              width="13"
              height="13"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="1.9"
              strokeLinecap="round"
              strokeLinejoin="round"
              aria-hidden="true"
            >
              <path d="m16 3 5 5M4 15 16 3a3.54 3.54 0 0 1 5 5L9 20l-6 1 1-6Z" />
            </svg>
          </button>
          <span className="terminal-comment-text" title={reservation.comment!}>
            {preview}
          </span>
        </span>
      ) : (
        <button
          id={`${id}-edit`}
          type="button"
          className="quiet small terminal-comment-add"
          aria-expanded={editing}
          onClick={() => (editing ? close() : open())}
        >
          Add comment
        </button>
      )}
      {editing && (
        <form
          id={`${id}-form`}
          className="terminal-comment-menu"
          onSubmit={(event) => {
            event.preventDefault();
            save.mutate(draft.trim() || null);
          }}
          onKeyDown={(event) => {
            if (event.key !== "Escape") return;
            event.preventDefault();
            event.stopPropagation();
            close();
          }}
        >
          <label htmlFor={id}>Comment</label>
          <textarea
            id={id}
            value={draft}
            onChange={(event) => setDraft(event.target.value)}
            maxLength={5000}
            rows={6}
            disabled={save.isPending}
            autoFocus
          />
          <div className="actions">
            <button
              type="submit"
              title="Save reservation comment"
              aria-busy={save.isPending}
              disabled={save.isPending}
            >
              {save.isPending ? "Saving…" : "Save comment"}
            </button>
            <button
              type="button"
              className="quiet small"
              disabled={save.isPending}
              title="Cancel comment changes"
              onClick={close}
            >
              Cancel
            </button>
            {reservation.comment && (
              <button
                id={`${id}-clear`}
                type="button"
                className="quiet small terminal-comment-clear"
                title="Clear reservation comment"
                aria-busy={save.isPending}
                disabled={save.isPending}
                onClick={() => save.mutate(null)}
              >
                Clear comment
              </button>
            )}
          </div>
          {save.isError && <p role="alert">{save.error.message}</p>}
        </form>
      )}
    </div>
  );
}
