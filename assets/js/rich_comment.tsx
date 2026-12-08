import React, { useEffect, useRef, useState } from "react";
import Quill from "quill";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import { deltaText, type Delta } from "./sample_prompts";

// Reservation comments are stored as Quill Delta JSON. Comments saved before
// that are plain text and load as one unformatted paragraph.
const FORMATS = [
  "bold",
  "italic",
  "underline",
  "strike",
  "list",
  "blockquote",
  "code-block",
  "link",
];
const TOOLBAR = [
  ["bold", "italic", "underline", "strike"],
  [{ list: "ordered" }, { list: "bullet" }],
  ["blockquote", "code-block", "link"],
  ["clean"],
];
const MAX_COMMENT_TEXT = 5000;

export function commentDelta(comment: string | null | undefined): Delta {
  if (!comment) return { ops: [] };
  try {
    const delta = JSON.parse(comment);
    if (Array.isArray(delta?.ops)) return delta;
  } catch {
    /* A plain-text comment. */
  }
  return {
    ops: [{ insert: comment.endsWith("\n") ? comment : `${comment}\n` }],
  };
}

// The comment on one line, for compact spots and tooltips.
export const commentLine = (comment: string | null | undefined) =>
  deltaText(commentDelta(comment)).replace(/\s+/g, " ").trim();

// Throws when the comment's text is over the limit; returns what to save.
export function commentToSave(value: string | null | undefined) {
  const text = deltaText(commentDelta(value));
  if (text.length > MAX_COMMENT_TEXT)
    throw new Error(
      `Notes can be up to ${MAX_COMMENT_TEXT.toLocaleString()} characters`,
    );
  return text ? value! : null;
}

function useQuill(
  host: React.RefObject<HTMLDivElement | null>,
  options: {
    id?: string;
    comment: string | null | undefined;
    label: string;
    onChange?: (value: string | null) => void;
    autoFocus?: boolean;
  },
) {
  const editor = useRef<Quill | null>(null);
  const changeHandler = useRef(options.onChange);
  changeHandler.current = options.onChange;
  const editable = !!options.onChange;
  // An editor owns its content once loaded; a view follows the comment.
  const content = editable ? null : options.comment;

  useEffect(() => {
    const element = host.current;
    if (!element) return;
    const container = document.createElement("div");
    element.append(container);
    const quill = new Quill(container, {
      theme: "snow",
      modules: { toolbar: editable ? TOOLBAR : false },
      formats: FORMATS,
      readOnly: !editable,
      placeholder: editable ? "What should happen next?" : undefined,
    });
    editor.current = quill;
    if (options.id) quill.root.id = options.id;
    quill.root.setAttribute("role", "textbox");
    quill.root.setAttribute("aria-multiline", "true");
    quill.root.setAttribute("aria-label", options.label);
    if (!editable) quill.root.setAttribute("aria-readonly", "true");
    quill.setContents(
      commentDelta(options.comment) as Parameters<Quill["setContents"]>[0],
      "silent",
    );
    if (options.autoFocus) quill.focus();
    const changed = () =>
      changeHandler.current?.(
        quill.getText().trim() ? JSON.stringify(quill.getContents()) : null,
      );
    quill.on("text-change", changed);
    return () => {
      quill.off("text-change", changed);
      editor.current = null;
      // Snow puts the toolbar beside the container, so clear both.
      element.replaceChildren();
    };
  }, [editable, content]);

  return editor;
}

export function CommentEditor({
  id,
  comment,
  label,
  disabled,
  autoFocus,
  onChange,
}: {
  id?: string;
  comment: string | null | undefined;
  label: string;
  disabled?: boolean;
  autoFocus?: boolean;
  onChange: (value: string | null) => void;
}) {
  const host = useRef<HTMLDivElement>(null);
  const editor = useQuill(host, { id, comment, label, onChange, autoFocus });
  useEffect(() => editor.current?.enable(!disabled), [disabled]);
  return <div ref={host} className="comment-editor-host" />;
}

export function CommentView({
  comment,
  label = "Notes",
}: {
  comment: string;
  label?: string;
}) {
  const host = useRef<HTMLDivElement>(null);
  useQuill(host, { comment, label });
  return <div ref={host} className="comment-view" />;
}

// One viewer for the whole page, so it stays open after the hover card or
// menu that opened it closes. A directory's comment can be edited in it.
const SHOW_COMMENT = "minions:show-comment";
// The pointer left a comment that hovering opened.
const LEAVE_COMMENT = "minions:leave-comment";
type Shown = {
  comment: string | null;
  label: string;
  anchor: DOMRect;
  directoryId?: string;
  editing?: boolean;
  // Opened by hovering: it closes when the pointer leaves it and its comment.
  hover?: boolean;
};
const HOVER_DELAY_MS = 500;
// Time to move the pointer from the comment onto the viewer.
const LEAVE_GRACE_MS = 300;
let hoverTimer: number | undefined;

const dispatchShow = (target: HTMLElement, detail: Omit<Shown, "anchor">) =>
  window.dispatchEvent(
    new CustomEvent<Shown>(SHOW_COMMENT, {
      detail: { ...detail, anchor: target.getBoundingClientRect() },
    }),
  );

function showComment(
  event: React.MouseEvent<HTMLElement>,
  detail: Omit<Shown, "anchor">,
) {
  // Clicks would otherwise open the session or row the comment sits on.
  event.stopPropagation();
  event.preventDefault();
  window.clearTimeout(hoverTimer);
  dispatchShow(event.currentTarget, detail);
}

// Hovering a comment with a mouse for half a second opens it too.
const hoverProps = (detail: Omit<Shown, "anchor">) => ({
  onPointerEnter: (event: React.PointerEvent<HTMLElement>) => {
    if (event.pointerType !== "mouse") return;
    const target = event.currentTarget;
    window.clearTimeout(hoverTimer);
    hoverTimer = window.setTimeout(
      () => dispatchShow(target, { ...detail, hover: true }),
      HOVER_DELAY_MS,
    );
  },
  onPointerLeave: () => {
    window.clearTimeout(hoverTimer);
    window.dispatchEvent(new Event(LEAVE_COMMENT));
  },
});

// A one-line comment that opens the whole comment, formatted, when clicked.
// With a directory, the opened comment can be edited.
export function CommentPeek({
  comment,
  label = "Notes",
  className,
  directoryId,
}: {
  comment: string;
  label?: string;
  className?: string;
  directoryId?: string;
}) {
  const line = commentLine(comment);
  return (
    <button
      type="button"
      className={["comment-peek", className].filter(Boolean).join(" ")}
      title="Show all the notes"
      aria-haspopup="dialog"
      {...hoverProps({ comment, label, directoryId })}
      onClick={(event) => showComment(event, { comment, label, directoryId })}
    >
      {line}
    </button>
  );
}

// A table cell's directory notes: their first line, or Add notes.
export function DirectoryCommentCell({
  id,
  directoryId,
  comment,
  className = "table-comment",
  addClassName = "table-comment-add",
  wrap = false,
}: {
  id: string;
  directoryId: string;
  comment: string | null | undefined;
  className?: string;
  addClassName?: string;
  // Wraps onto a few lines before the ellipsis instead of one.
  wrap?: boolean;
}) {
  const label = "Directory notes";
  return commentLine(comment) ? (
    <CommentPeek
      comment={comment!}
      label={label}
      directoryId={directoryId}
      className={wrap ? `${className} table-comment-wrap` : className}
    />
  ) : (
    <button
      id={id}
      type="button"
      className={`secondary small ${addClassName}`}
      aria-haspopup="dialog"
      onClick={(event) =>
        showComment(event, {
          comment: null,
          label,
          directoryId,
          editing: true,
        })
      }
    >
      Add notes
    </button>
  );
}

function PencilIcon() {
  return (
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
  );
}

const VIEWER_WIDTH = 480;

// Mounted once at the app root. A popover, so it sits above hover cards and
// dialogs. It closes on Escape or a click outside, except while editing, so a
// stray click can't drop a draft. One opened by hovering also closes when the
// pointer leaves both it and its comment.
export function CommentViewer() {
  const [shown, setShown] = useState<Shown | null>(null);
  const [draft, setDraft] = useState<string | null>(null);
  const [confirmingClear, setConfirmingClear] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const leaveTimer = useRef<number | undefined>(undefined);
  const cache = useQueryClient();
  const save = useMutation({
    mutationFn: ({
      directoryId,
      comment,
    }: {
      directoryId: string;
      comment: string | null;
    }) =>
      unwrap(
        rpc.updateDirectoryComment({
          headers: headers(),
          input: { directoryId, comment: commentToSave(comment) },
        }),
      ),
    onSuccess: (_, { comment }) => {
      setConfirmingClear(false);
      void cache.invalidateQueries({ queryKey: ["dashboard"] });
      const saved = comment && commentToSave(comment);
      setShown((current) =>
        current && saved
          ? { ...current, comment: saved, editing: false }
          : null,
      );
    },
  });
  const editing = !!shown?.editing;
  useEffect(() => {
    const show = (event: Event) => {
      const next = (event as CustomEvent<Shown>).detail;
      window.clearTimeout(leaveTimer.current);
      setShown((current) => {
        // Hovering another comment never replaces one being edited.
        if (current?.editing && next.hover) return current;
        save.reset();
        setConfirmingClear(false);
        setDraft(next.comment);
        return next;
      });
    };
    const leave = () => {
      window.clearTimeout(leaveTimer.current);
      leaveTimer.current = window.setTimeout(
        () =>
          setShown((current) =>
            current?.hover && !current.editing ? null : current,
          ),
        LEAVE_GRACE_MS,
      );
    };
    window.addEventListener(SHOW_COMMENT, show);
    window.addEventListener(LEAVE_COMMENT, leave);
    return () => {
      window.removeEventListener(SHOW_COMMENT, show);
      window.removeEventListener(LEAVE_COMMENT, leave);
      window.clearTimeout(leaveTimer.current);
    };
  }, []);
  useEffect(() => {
    const element = box.current;
    if (!element || !shown) return;
    try {
      element.showPopover();
    } catch {
      /* Without popover support it still renders in the page. */
    }
  }, [shown?.anchor]);
  useEffect(() => {
    if (!shown || editing) return;
    const outside = (event: PointerEvent) => {
      if (!event.composedPath().includes(box.current!)) setShown(null);
    };
    const escape = (event: KeyboardEvent) => {
      if (event.key === "Escape") setShown(null);
    };
    document.addEventListener("pointerdown", outside, true);
    document.addEventListener("keydown", escape);
    return () => {
      document.removeEventListener("pointerdown", outside, true);
      document.removeEventListener("keydown", escape);
    };
  }, [shown, editing]);
  if (!shown) return null;
  const width = Math.min(VIEWER_WIDTH, window.innerWidth - 32);
  const left = Math.max(
    16,
    Math.min(shown.anchor.left, window.innerWidth - width - 16),
  );
  const below = shown.anchor.bottom + 6;
  const top = below + 120 < window.innerHeight ? below : 16;
  const startEditing = () => {
    save.reset();
    setConfirmingClear(false);
    setDraft(shown.comment);
    setShown({ ...shown, editing: true, hover: false });
  };
  // Cancelling Add notes leaves nothing to show.
  const stopEditing = () =>
    setShown(shown.comment ? { ...shown, editing: false } : null);
  return (
    <div
      ref={box}
      key={`${shown.anchor.top},${shown.anchor.left}`}
      id="comment-viewer"
      className="comment-viewer"
      popover="manual"
      role="dialog"
      aria-label={shown.label}
      style={{ top, left, width }}
      onPointerEnter={() => window.clearTimeout(leaveTimer.current)}
      onPointerLeave={(event) =>
        event.pointerType === "mouse" &&
        window.dispatchEvent(new Event(LEAVE_COMMENT))
      }
    >
      <div className="comment-viewer-heading">
        <strong>{shown.label}</strong>
        <span className="comment-viewer-tools">
          {shown.directoryId && !editing && (
            <button
              id="comment-viewer-edit"
              type="button"
              className="comment-viewer-edit"
              aria-label="Edit notes"
              title="Edit notes"
              onClick={startEditing}
            >
              <PencilIcon />
            </button>
          )}
          <button
            type="button"
            className="comment-viewer-close"
            aria-label="Close notes"
            title="Close"
            onClick={() => setShown(null)}
          >
            ×
          </button>
        </span>
      </div>
      {editing && shown.directoryId ? (
        <form
          id="comment-viewer-form"
          onSubmit={(event) => {
            event.preventDefault();
            save.mutate({ directoryId: shown.directoryId!, comment: draft });
          }}
          onKeyDown={(event) => {
            if (event.key !== "Escape") return;
            event.preventDefault();
            event.stopPropagation();
            stopEditing();
          }}
        >
          <CommentEditor
            id="comment-viewer-editor"
            comment={shown.comment}
            label={shown.label}
            onChange={setDraft}
            disabled={save.isPending}
            autoFocus
          />
          <div className="actions">
            {shown.comment && (
              <button
                id="comment-viewer-clear"
                type="button"
                className="quiet small"
                aria-busy={save.isPending}
                disabled={save.isPending}
                onClick={() => setConfirmingClear(true)}
              >
                Clear notes
              </button>
            )}
            <button
              type="button"
              className="quiet small"
              disabled={save.isPending}
              onClick={stopEditing}
            >
              Cancel
            </button>
            <button
              type="submit"
              aria-busy={save.isPending}
              disabled={save.isPending}
            >
              {save.isPending ? "Saving…" : "Save notes"}
            </button>
          </div>
          {save.isError && (
            <p role="alert" className="error">
              {save.error.message}
            </p>
          )}
        </form>
      ) : (
        <CommentView comment={shown.comment ?? ""} label={shown.label} />
      )}
      {editing && confirmingClear && shown.directoryId && (
        <ClearNotesDialog
          clearing={save.isPending}
          onConfirm={() =>
            save.mutate(
              { directoryId: shown.directoryId!, comment: null },
              { onError: () => setConfirmingClear(false) },
            )
          }
          onClose={() => setConfirmingClear(false)}
        />
      )}
    </div>
  );
}

function ClearNotesDialog({
  clearing,
  onConfirm,
  onClose,
}: {
  clearing: boolean;
  onConfirm: () => void;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => dialog?.close();
  }, []);
  return (
    <dialog
      ref={ref}
      id="comment-clear-dialog"
      aria-labelledby="comment-clear-title"
      aria-describedby="comment-clear-description"
      onCancel={(event) => {
        event.preventDefault();
        if (!clearing) onClose();
      }}
    >
      <h2 id="comment-clear-title">Clear notes?</h2>
      <p id="comment-clear-description">
        These notes will be deleted. This can’t be undone.
      </p>
      <div className="dialog-footer">
        <button
          id="comment-clear-cancel"
          type="button"
          className="secondary"
          disabled={clearing}
          onClick={onClose}
        >
          Cancel
        </button>
        <button
          id="comment-clear-confirm"
          type="button"
          className="danger"
          aria-busy={clearing}
          disabled={clearing}
          onClick={onConfirm}
        >
          {clearing ? "Clearing…" : "Clear notes"}
        </button>
      </div>
    </dialog>
  );
}
