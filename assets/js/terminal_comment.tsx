import React, { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, loadWorkspace, rpc, unwrap, type Dashboard } from "./api";
import {
  CommentEditor,
  CommentPeek,
  commentLine,
  commentToSave,
} from "./rich_comment";

export function TerminalComment({ directoryId }: { directoryId: string }) {
  const workspace = useQuery({
    queryKey: ["dashboard", "workspace"],
    queryFn: loadWorkspace,
    staleTime: 5_000,
  });
  const directory = workspace.data?.directories.find(
    (entry) => entry.id === directoryId,
  );
  if (!directory)
    return (
      <button
        type="button"
        className="quiet small"
        disabled
        title={
          workspace.isError
            ? "Could not load the directory's comment"
            : "Loading comment…"
        }
      >
        {workspace.isError ? "Comment unavailable" : "Add comment"}
      </button>
    );
  return <DirectoryComment key={directory.id} directory={directory} />;
}

function DirectoryComment({
  directory,
}: {
  directory: Dashboard["directories"][number];
}) {
  const cache = useQueryClient();
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState<string | null>(null);
  const save = useMutation({
    mutationFn: async (comment: string | null) =>
      unwrap(
        rpc.updateDirectoryComment({
          headers: headers(),
          input: {
            directoryId: directory.id,
            comment: commentToSave(comment),
          },
        }),
      ),
    onSuccess: async () => {
      await cache.invalidateQueries({ queryKey: ["dashboard"] });
      setEditing(false);
    },
  });
  const id = `terminal-comment-${directory.id}`;
  const preview = commentLine(directory.comment);
  const open = () => {
    setDraft(directory.comment || null);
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
          <CommentPeek
            comment={directory.comment!}
            className="terminal-comment-text"
          />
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
            save.mutate(draft);
          }}
          onKeyDown={(event) => {
            if (event.key !== "Escape") return;
            event.preventDefault();
            event.stopPropagation();
            close();
          }}
        >
          <span aria-hidden="true">Comment</span>
          <CommentEditor
            id={id}
            comment={directory.comment}
            label="Comment"
            onChange={setDraft}
            disabled={save.isPending}
            autoFocus
          />
          <div className="actions">
            <button
              type="submit"
              title="Save directory comment"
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
            {directory.comment && (
              <button
                id={`${id}-clear`}
                type="button"
                className="quiet small terminal-comment-clear"
                title="Clear directory comment"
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
