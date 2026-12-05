import React, { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";

// Asks before stopping a session. It stays open, busy, until onConfirm
// settles; the caller reports any failure itself.
export function StopSessionDialog({
  id,
  title,
  description,
  onConfirm,
  onClose,
  children,
}: {
  id: string;
  title: string;
  description: string;
  // Shown under the description, such as the session's header links.
  children?: React.ReactNode;
  onConfirm: () => Promise<unknown>;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const [stopping, setStopping] = useState(false);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    // A stop is irreversible, so Cancel takes focus rather than the first link.
    document.getElementById(`${id}-cancel`)?.focus();
    return () => dialog?.close();
  }, []);
  // In the body, so the session panel's focus trap and Esc handling leave it
  // be; the host keeps the app's styles without adding a box.
  return createPortal(
    <div className="app-shell stop-session-dialog-host">
      <dialog
        ref={ref}
        id={id}
        aria-labelledby={`${id}-title`}
        aria-describedby={`${id}-description`}
        onKeyDown={(event) => {
          if (event.key === "Escape") event.stopPropagation();
        }}
        onCancel={(event) => {
          event.preventDefault();
          if (!stopping) onClose();
        }}
      >
        <h2 id={`${id}-title`}>{title}</h2>
        <p id={`${id}-description`}>{description}</p>
        {children}
        <div className="dialog-footer">
          <button
            id={`${id}-cancel`}
            type="button"
            className="secondary"
            disabled={stopping}
            onClick={onClose}
          >
            Cancel
          </button>
          <button
            id={`${id}-confirm`}
            type="button"
            className="danger"
            aria-busy={stopping}
            disabled={stopping}
            onClick={async () => {
              setStopping(true);
              try {
                await onConfirm();
              } finally {
                onClose();
              }
            }}
          >
            {stopping ? "Stopping…" : "Stop session"}
          </button>
        </div>
      </dialog>
    </div>,
    document.body,
  );
}
