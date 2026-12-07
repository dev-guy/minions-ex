import React, { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { headers, rpc, unwrap } from "./api";

// The session a preview shows: an agent run or a shell terminal. With `open`,
// clicking the preview opens the session.
type PreviewTarget = {
  kind: "agent" | "shell";
  sessionId: string;
  open?: () => void;
  // The session's reservation comment, shown above its screen.
  comment?: string | null;
};

export const HOVER_DELAY_MS = 500;
// Time to move the pointer from the control onto its preview.
const LEAVE_GRACE_MS = 300;
const GAP = 12;

type Preview = {
  key: string;
  top: number;
  left: number;
  width: number;
  comment?: string | null;
  output?: string;
  error?: string;
};

// Hovering a session control for half a second shows its tmux window's
// visible screen beside it, or beside the menu that holds it: to the right, or
// to the left for a menu at the window's right edge. Leaving both the control
// and the preview hides it.
export function useTerminalPreview(
  menu?: React.RefObject<HTMLElement | null>,
  side: "right" | "left" = "right",
) {
  const [preview, setPreview] = useState<Preview | null>(null);
  const timer = useRef<number | undefined>(undefined);
  const leaveTimer = useRef<number | undefined>(undefined);
  const current = useRef<string | null>(null);
  const open = useRef<(() => void) | undefined>(undefined);
  const removePreview = () => {
    current.current = null;
    open.current = undefined;
    setPreview(null);
  };
  const hide = () => {
    window.clearTimeout(timer.current);
    window.clearTimeout(leaveTimer.current);
    removePreview();
  };
  // Leaving a control cancels its pending preview and removes a shown one after
  // the grace period. It leaves alone a preview pending for the next control,
  // so moving from one row to another still shows the second.
  const hideSoon = () => {
    window.clearTimeout(timer.current);
    window.clearTimeout(leaveTimer.current);
    leaveTimer.current = window.setTimeout(removePreview, LEAVE_GRACE_MS);
  };
  useEffect(
    () => () => {
      window.clearTimeout(timer.current);
      window.clearTimeout(leaveTimer.current);
    },
    [],
  );
  // A shown preview closes on a click elsewhere or on Escape. Its own toggle
  // button and the preview itself handle their clicks.
  const shown = preview !== null;
  useEffect(() => {
    if (!shown) return;
    const pointer = (event: PointerEvent) => {
      if (
        !(event.target instanceof Element) ||
        !event.target.closest(".terminal-history-peek, .terminal-preview")
      )
        hide();
    };
    const key = (event: KeyboardEvent) => {
      if (event.key === "Escape") hide();
    };
    document.addEventListener("pointerdown", pointer, true);
    document.addEventListener("keydown", key);
    return () => {
      document.removeEventListener("pointerdown", pointer, true);
      document.removeEventListener("keydown", key);
    };
  }, [shown]);

  const show = (entry: PreviewTarget, target: HTMLElement) => {
    const key = `${entry.kind}:${entry.sessionId}`;
    window.clearTimeout(leaveTimer.current);
    current.current = key;
    open.current = entry.open;
    const anchor = target.getBoundingClientRect();
    const box = menu?.current?.getBoundingClientRect() ?? anchor;
    const width = Math.min(760, window.innerWidth - 2 * GAP);
    const left = Math.max(
      GAP,
      Math.min(
        side === "left" ? box.left - GAP - width : box.right + GAP,
        window.innerWidth - width - GAP,
      ),
    );
    setPreview({ key, top: anchor.top, left, width, comment: entry.comment });
    loadTerminalPreview(entry)
      .then((output) => {
        if (current.current === key)
          setPreview((shown) => shown && { ...shown, output });
      })
      .catch((failure: unknown) => {
        if (current.current === key)
          setPreview(
            (shown) =>
              shown && {
                ...shown,
                error:
                  failure instanceof Error
                    ? failure.message
                    : "The terminal preview is unavailable.",
              },
          );
      });
  };

  // Shows the preview at once, or hides it when it already shows this session.
  const toggle = (entry: PreviewTarget, target: HTMLElement) => {
    window.clearTimeout(timer.current);
    if (current.current === `${entry.kind}:${entry.sessionId}`) hide();
    else show(entry, target);
  };

  const hoverProps = (entry: PreviewTarget) => ({
    onPointerEnter: (event: React.PointerEvent<HTMLElement>) => {
      const target = event.currentTarget;
      window.clearTimeout(timer.current);
      timer.current = window.setTimeout(
        () => show(entry, target),
        HOVER_DELAY_MS,
      );
    },
    onPointerLeave: hideSoon,
  });

  const element = preview
    ? createPortal(
        <TerminalPreview
          preview={preview}
          onPointerEnter={() => window.clearTimeout(leaveTimer.current)}
          onPointerLeave={hide}
          onOpen={
            open.current &&
            (() => {
              const openSession = open.current;
              hide();
              openSession?.();
            })
          }
          onPlaced={(height) =>
            setPreview((shown) => {
              const top = Math.max(
                GAP,
                Math.min(shown!.top, window.innerHeight - height - GAP),
              );
              return shown && shown.top !== top ? { ...shown, top } : shown;
            })
          }
        />,
        document.body,
      )
    : null;

  return { hoverProps, toggle, hide, element, showing: preview?.key ?? null };
}

function TerminalPreview({
  preview,
  onPlaced,
  onPointerEnter,
  onPointerLeave,
  onOpen,
}: {
  preview: Preview;
  onPlaced: (height: number) => void;
  onPointerEnter: () => void;
  onPointerLeave: () => void;
  onOpen?: () => void;
}) {
  const box = useRef<HTMLDivElement>(null);
  // Keeps the preview inside the window once its content sets its height.
  useEffect(() => {
    if (box.current) onPlaced(box.current.offsetHeight);
  }, [preview.output, preview.error, preview.comment]);
  return (
    <div
      ref={box}
      className={`terminal-preview${onOpen ? " terminal-preview-openable" : ""}`}
      role="tooltip"
      title={onOpen ? "Open this session" : undefined}
      style={{ top: preview.top, left: preview.left, width: preview.width }}
      onPointerEnter={onPointerEnter}
      onPointerLeave={onPointerLeave}
      onClick={onOpen}
    >
      {preview.comment && (
        <p className="terminal-preview-comment">{preview.comment}</p>
      )}
      {preview.output !== undefined ? (
        <pre style={{ fontSize: fitFontSize(preview.output, preview.width) }}>
          {preview.output || " "}
        </pre>
      ) : preview.error ? (
        <p className="terminal-preview-status">{preview.error}</p>
      ) : (
        <p className="terminal-preview-status">Loading preview…</p>
      )}
    </div>
  );
}

// A session's tmux window's visible screen, without trailing blank lines.
export async function loadTerminalPreview(entry: PreviewTarget) {
  const result = await unwrap(
    rpc.agentAction({
      headers: headers(),
      input: {
        operation: "preview_session",
        params: { session_id: entry.sessionId, kind: entry.kind },
      },
    }),
  );
  return (result as { output: string }).output.replace(/\s+$/, "");
}

// Shrinks the text so the pane's widest line fits, within readable limits.
export function fitFontSize(output: string, width: number) {
  const columns = Math.max(1, ...output.split("\n").map((line) => line.length));
  // A monospace character is about 0.6em wide; 24px is the side padding.
  return Math.max(7, Math.min(11, (width - 24) / (columns * 0.6)));
}
