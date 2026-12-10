import React, { useEffect, useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import type { Run } from "./agent_actions";
import { formatDateTime } from "./dates";
import { harnessLabel, useHarnesses } from "./harnesses";
import {
  agentAction as action,
  ResumeForm,
  unavailable,
  type Conversation,
} from "./resume_conversation";
import { useOpenSession } from "./terminal_history_menu";
import { workspaceSessionsKey } from "./workspace_sessions";

export function DirectoryConversations({
  id,
  path,
  name,
  branch,
  label = "Browse sessions",
}: {
  id: string;
  path: string;
  name: string;
  branch?: string | null;
  // Shorter beside the open-sessions button.
  label?: string;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [open, setOpen] = useState(false);
  const [pending, setPending] = useState<string>();
  const [error, setError] = useState("");
  const [page, setPage] = useState(0);
  const [includeStopped, setIncludeStopped] = useState(false);
  // The conversation whose run settings are being chosen.
  const [resuming, setResuming] = useState<Conversation>();
  const client = useQueryClient();
  const harnesses = useHarnesses().data;
  const terminal = useOpenSession();
  const key = ["directory-conversations", id];
  const rowsKey = [...key, page, includeStopped];
  const query = useQuery({
    queryKey: rowsKey,
    queryFn: () =>
      action<{ rows: Conversation[]; has_more: boolean }>(
        "directory_conversations",
        {
          directory_id: id,
          offset: page * 10,
          include_stopped: includeStopped,
        },
      ),
    enabled: open,
  });

  useEffect(() => {
    if (open && !dialog.current?.open) dialog.current?.showModal();
  }, [open]);

  function chooseSettings(row: Conversation) {
    setError("");
    setResuming(row);
  }

  async function openConversation(
    row: Conversation,
    settings: Record<string, unknown> = {},
  ) {
    if (!terminal || pending) return;
    setError("");
    setPending(row.session_id);
    try {
      const run = await action<Run>(
        row.kind === "shell"
          ? "attach_terminal"
          : row.conversation_action === "open"
            ? "attach"
            : "resume_conversation",
        { session_id: row.session_id, ...settings },
      );
      void client.invalidateQueries({ queryKey: key });
      void client.invalidateQueries({ queryKey: workspaceSessionsKey });
      terminal.open({
        kind: row.kind,
        sessionId: run.session_id,
        directoryId: id,
        directoryName: name,
        path,
        name:
          run.name ||
          row.name ||
          (row.agent ? harnessLabel(harnesses, row.agent) : "Shell"),
        ticket: run.ticket || row.ticket || undefined,
        visitedAt: Date.now(),
      });
      dialog.current?.close();
    } catch (err) {
      setError(
        err instanceof Error
          ? err.message
          : "Unable to open this conversation.",
      );
      void query.refetch();
    } finally {
      setPending(undefined);
    }
  }

  return (
    <>
      <button
        id={`browse-sessions-${id}`}
        className="secondary small"
        type="button"
        title="Browse and resume this directory's sessions"
        aria-haspopup="dialog"
        aria-label={`Browse sessions for ${name}`}
        onClick={() => {
          setError("");
          setPage(0);
          setIncludeStopped(false);
          setResuming(undefined);
          setOpen(true);
        }}
      >
        {label}
      </button>
      {open && (
        <dialog
          ref={dialog}
          className="directory-conversations-dialog"
          aria-labelledby={`directory-conversations-${id}`}
          onClose={() => setOpen(false)}
          onCancel={(event) => {
            if (pending) event.preventDefault();
          }}
        >
          <h3 id={`directory-conversations-${id}`}>Sessions · {name}</h3>
          <p>
            <code>{path}</code>
          </p>
          {resuming ? (
            <ResumeForm
              id={id}
              row={resuming}
              pending={!!pending}
              error={error}
              onCancel={() => {
                setError("");
                setResuming(undefined);
              }}
              onSubmit={(settings) => void openConversation(resuming, settings)}
            />
          ) : (
            <>
              <label className="directory-conversations-toggle">
                <input
                  type="checkbox"
                  checked={includeStopped}
                  onChange={(event) => {
                    setIncludeStopped(event.target.checked);
                    setPage(0);
                  }}
                  disabled={!!pending}
                />{" "}
                Show explicitly closed sessions
              </label>
              {query.isPending && <p role="status">Loading sessions…</p>}
              {query.isError && <p role="alert">Could not load sessions.</p>}
              {query.data?.rows.length === 0 && (
                <p>No sessions to show for this directory.</p>
              )}
              {error && (
                <p className="error" role="alert">
                  {error}
                </p>
              )}
              <ul className="directory-conversations-list">
                {query.data?.rows.map((row) => {
                  const live = row.conversation_action === "open";
                  const resumable = row.conversation_action === "resume";
                  const wrongBranch =
                    resumable && branch != null && row.branch !== branch;
                  const label = row.agent
                    ? harnessLabel(harnesses, row.agent)
                    : "Shell";
                  const state = live
                    ? "Live"
                    : row.status === "stopped"
                      ? "Explicitly closed"
                      : row.status === "interrupted"
                        ? "Interrupted"
                        : row.conversation_action === "starting"
                          ? "Starting"
                          : "Ended";
                  return (
                    <li key={row.session_id} className="stack-tight">
                      <strong>
                        {row.name ? `${row.name} (${label})` : label}
                      </strong>
                      <small>
                        {row.yolo && (
                          <>
                            <strong className="yolo-on">YOLO</strong>
                            {" · "}
                          </>
                        )}
                        {[
                          state,
                          formatDateTime(row.last_interaction_at),
                          row.branch,
                          row.ticket &&
                            `${row.ticket.identifier}: ${row.ticket.title}`,
                        ]
                          .filter(Boolean)
                          .join(" · ")}
                      </small>
                      <div className="actions">
                        {(live || resumable) && (
                          <button
                            className="secondary small"
                            type="button"
                            disabled={!!pending || !terminal || wrongBranch}
                            onClick={() =>
                              live
                                ? void openConversation(row)
                                : chooseSettings(row)
                            }
                          >
                            {pending === row.session_id
                              ? "Opening…"
                              : live
                                ? "Open terminal"
                                : "Resume conversation…"}
                          </button>
                        )}
                        {wrongBranch && (
                          <small>Switch to {row.branch} before resuming.</small>
                        )}
                        {!live && !resumable && (
                          <small>{unavailable[row.conversation_action]}</small>
                        )}
                      </div>
                    </li>
                  );
                })}
              </ul>
              <div className="dialog-footer">
                {(page > 0 || query.data?.has_more) && (
                  <div className="actions directory-conversations-pagination">
                    <button
                      type="button"
                      className="secondary small"
                      disabled={!page || !!pending}
                      onClick={() => setPage(page - 1)}
                    >
                      Previous
                    </button>
                    <span>Page {page + 1}</span>
                    <button
                      type="button"
                      className="secondary small"
                      disabled={!query.data?.has_more || !!pending}
                      onClick={() => setPage(page + 1)}
                    >
                      Next
                    </button>
                  </div>
                )}
                <button
                  type="button"
                  className="secondary"
                  disabled={!!pending}
                  onClick={() => dialog.current?.close()}
                >
                  Close
                </button>
              </div>
            </>
          )}
        </dialog>
      )}
    </>
  );
}
