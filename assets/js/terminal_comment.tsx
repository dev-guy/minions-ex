import React from "react";
import { useQuery } from "@tanstack/react-query";
import { loadWorkspace } from "./api";
import { CheckoutCommentCell } from "./rich_comment";

// The session header's checkout notes. Clicking or hovering them shows them
// whole, where the pencil edits them; with none, Add notes opens the editor.
export function TerminalComment({ checkoutId }: { checkoutId: string }) {
  const workspace = useQuery({
    queryKey: ["dashboard", "workspace"],
    queryFn: loadWorkspace,
    staleTime: 5_000,
  });
  const checkout = workspace.data?.checkouts.find(
    (entry) => entry.id === checkoutId,
  );
  return (
    <div className="terminal-comment">
      {checkout ? (
        <CheckoutCommentCell
          id={`terminal-comment-${checkout.id}-add`}
          checkoutId={checkout.id}
          comment={checkout.comment}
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
              ? "Could not load the checkout's notes"
              : "Loading notes…"
          }
        >
          {workspace.isError ? "Notes unavailable" : "Add notes"}
        </button>
      )}
    </div>
  );
}
