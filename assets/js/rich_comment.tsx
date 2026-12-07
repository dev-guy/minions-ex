import React, { useEffect, useRef, useState } from "react";
import Quill from "quill";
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
      `Comments can be up to ${MAX_COMMENT_TEXT.toLocaleString()} characters`,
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

// A dialog field: the editor plus a hidden input the form submits.
export function CommentField({
  name,
  label,
  value,
}: {
  name: string;
  label: string;
  value?: string;
}) {
  const [draft, setDraft] = useState<string | null>(value || null);
  return (
    <div className="comment-field">
      <span aria-hidden="true">{label}</span>
      <CommentEditor comment={value} label={label} onChange={setDraft} />
      <input type="hidden" name={name} value={draft ?? ""} />
    </div>
  );
}

export function CommentView({
  comment,
  label = "Comment",
}: {
  comment: string;
  label?: string;
}) {
  const host = useRef<HTMLDivElement>(null);
  useQuill(host, { comment, label });
  return <div ref={host} className="comment-view" />;
}

// One viewer for the whole page, so it stays open after the hover card or
// menu that opened it closes.
const SHOW_COMMENT = "minions:show-comment";
type Shown = { comment: string; label: string; anchor: DOMRect };

// A one-line comment that opens the whole comment, formatted, when clicked.
export function CommentPeek({
  comment,
  label = "Comment",
  className,
}: {
  comment: string;
  label?: string;
  className?: string;
}) {
  const line = commentLine(comment);
  return (
    <button
      type="button"
      className={["comment-peek", className].filter(Boolean).join(" ")}
      title="Show the whole comment"
      aria-haspopup="dialog"
      onClick={(event) => {
        // Clicks would otherwise open the session the comment sits on.
        event.stopPropagation();
        event.preventDefault();
        window.dispatchEvent(
          new CustomEvent<Shown>(SHOW_COMMENT, {
            detail: {
              comment,
              label,
              anchor: event.currentTarget.getBoundingClientRect(),
            },
          }),
        );
      }}
    >
      {line}
    </button>
  );
}

const VIEWER_WIDTH = 480;

// Mounted once at the app root. A popover, so it sits above hover cards and
// dialogs, and closes on Escape or a click outside.
export function CommentViewer() {
  const [shown, setShown] = useState<Shown | null>(null);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const show = (event: Event) =>
      setShown((event as CustomEvent<Shown>).detail);
    window.addEventListener(SHOW_COMMENT, show);
    return () => window.removeEventListener(SHOW_COMMENT, show);
  }, []);
  useEffect(() => {
    const element = box.current;
    if (!element || !shown) return;
    const closed = (event: Event) => {
      if ((event as ToggleEvent).newState === "closed") setShown(null);
    };
    element.addEventListener("toggle", closed);
    try {
      element.showPopover();
    } catch {
      /* Without popover support it still renders in the page. */
    }
    return () => element.removeEventListener("toggle", closed);
  }, [shown]);
  if (!shown) return null;
  const width = Math.min(VIEWER_WIDTH, window.innerWidth - 32);
  const left = Math.max(
    16,
    Math.min(shown.anchor.left, window.innerWidth - width - 16),
  );
  const below = shown.anchor.bottom + 6;
  const top = below + 120 < window.innerHeight ? below : 16;
  return (
    <div
      ref={box}
      key={`${shown.anchor.top},${shown.anchor.left},${shown.comment}`}
      id="comment-viewer"
      className="comment-viewer"
      popover="auto"
      role="dialog"
      aria-label={shown.label}
      style={{ top, left, width }}
    >
      <div className="comment-viewer-heading">
        <strong>{shown.label}</strong>
        <button
          type="button"
          className="comment-viewer-close"
          aria-label="Close comment"
          title="Close"
          onClick={() => setShown(null)}
        >
          ×
        </button>
      </div>
      <CommentView comment={shown.comment} label={shown.label} />
    </div>
  );
}
