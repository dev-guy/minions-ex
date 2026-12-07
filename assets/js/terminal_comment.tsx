import React from "react";
import { useQuery } from "@tanstack/react-query";
import { loadWorkspace } from "./api";
import { DirectoryCommentCell } from "./rich_comment";

// The session header's directory notes. Clicking or hovering them shows them
// whole, where the pencil edits them; with none, Add notes opens the editor.
export function TerminalComment({ directoryId }: { directoryId: string }) {
  const workspace = useQuery({
    queryKey: ["dashboard", "workspace"],
    queryFn: loadWorkspace,
    staleTime: 5_000,
  });
  const directory = workspace.data?.directories.find(
    (entry) => entry.id === directoryId,
  );
  return (
    <div className="terminal-comment">
      {directory ? (
        <DirectoryCommentCell
          id={`terminal-comment-${directory.id}-add`}
          directoryId={directory.id}
          comment={directory.comment}
          className="terminal-comment-text"
          addClassName="terminal-comment-add"
        />
      ) : (
        <button
          type="button"
          className="secondary small"
          disabled
          title={
            workspace.isError
              ? "Could not load the directory's notes"
              : "Loading notes…"
          }
        >
          {workspace.isError ? "Notes unavailable" : "Add notes"}
        </button>
      )}
    </div>
  );
}
