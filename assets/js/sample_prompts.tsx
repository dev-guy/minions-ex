import React, { useEffect, useRef } from "react";
import Quill from "quill";

// Sample prompts are stored as Quill Delta JSON so they keep their formatting
// for reading; what an agent receives is only their plain text.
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
const MAX_INSTRUCTIONS = 10_000;

export type Delta = { ops: { insert?: unknown }[] };

const parse = (json: string): Delta => {
  try {
    const delta = JSON.parse(json);
    if (Array.isArray(delta?.ops)) return delta;
  } catch {
    /* Shown as empty; saving replaces it. */
  }
  return { ops: [] };
};

export const emptySamplePrompt = () =>
  JSON.stringify({ ops: [{ insert: "\n" }] });

type Op = { insert?: unknown; attributes?: Record<string, unknown> };

// The prompt as plain text: inline formats are dropped, but list items keep
// their numbers, bullets, checkboxes and nesting so steps stay readable.
export const samplePromptText = (json: string) => deltaText(parse(json));

export function deltaText(delta: Delta) {
  const lines: { text: string; attributes: Record<string, unknown> }[] = [];
  let text = "";
  for (const op of delta.ops as Op[]) {
    if (typeof op.insert !== "string") continue;
    const parts = op.insert.split("\n");
    parts.forEach((part, index) => {
      text += part;
      if (index < parts.length - 1) {
        // A newline's attributes format the line it ends.
        lines.push({ text, attributes: op.attributes ?? {} });
        text = "";
      }
    });
  }
  if (text) lines.push({ text, attributes: {} });

  // Ordered-list counters per nesting level; any other line ends the list.
  let counters: number[] = [];
  return lines
    .map(({ text, attributes }) => {
      const list = attributes.list;
      if (typeof list !== "string") {
        counters = [];
        return text;
      }
      const level =
        typeof attributes.indent === "number" ? attributes.indent : 0;
      counters = counters.slice(0, level + 1);
      const marker =
        list === "ordered"
          ? `${(counters[level] = (counters[level] ?? 0) + 1)}.`
          : list === "checked"
            ? "[x]"
            : list === "unchecked"
              ? "[ ]"
              : "-";
      if (list !== "ordered") counters[level] = 0;
      return `${"  ".repeat(level)}${marker} ${text}`;
    })
    .join("\n")
    .trim();
}

function RichPrompt({
  id,
  value,
  label,
  onChange,
}: {
  id: string;
  value: string;
  label: string;
  onChange?: (value: string) => void;
}) {
  const host = useRef<HTMLDivElement>(null);
  const changeHandler = useRef(onChange);
  changeHandler.current = onChange;
  const editable = !!onChange;

  // The editor owns its content after it loads, so later values are ignored.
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
      placeholder: editable ? "Write a prompt users can add…" : undefined,
    });
    quill.root.id = id;
    quill.root.setAttribute("role", "textbox");
    quill.root.setAttribute("aria-multiline", "true");
    quill.root.setAttribute("aria-label", label);
    if (!editable) quill.root.setAttribute("aria-readonly", "true");
    quill.setContents(
      parse(value) as Parameters<Quill["setContents"]>[0],
      "silent",
    );
    const changed = () =>
      changeHandler.current?.(JSON.stringify(quill.getContents()));
    quill.on("text-change", changed);
    return () => {
      quill.off("text-change", changed);
      element.replaceChildren();
    };
  }, [id, editable]);

  return (
    <div
      ref={host}
      className={["sample-prompt-host", !editable && "sample-prompt-readonly"]
        .filter(Boolean)
        .join(" ")}
    />
  );
}

export type SamplePromptDraft = { key: number; value: string };

let nextKey = 0;
export const toSamplePromptDrafts = (prompts: string[]): SamplePromptDraft[] =>
  prompts.map((value) => ({ key: nextKey++, value }));
export const newSamplePromptDraft = (): SamplePromptDraft => ({
  key: nextKey++,
  value: emptySamplePrompt(),
});

// Settings: edit, order and remove a skill's sample prompts.
export function SamplePromptsEditor({
  id,
  prompts,
  onChange,
}: {
  id: string;
  prompts: SamplePromptDraft[];
  onChange: (prompts: SamplePromptDraft[]) => void;
}) {
  const move = (index: number, offset: number) => {
    const next = [...prompts];
    const [prompt] = next.splice(index, 1);
    next.splice(index + offset, 0, prompt);
    onChange(next);
  };
  return (
    <>
      <p className="muted">
        Shown on the launch form; Add copies a prompt's text, without its
        formatting, into the additional instructions.
      </p>
      {prompts.length === 0 && <p className="muted">No sample prompts.</p>}
      <ol className="sample-prompt-list">
        {prompts.map((prompt, index) => (
          <li key={prompt.key} id={`${id}-sample-${index}`}>
            <RichPrompt
              id={`${id}-sample-editor-${prompt.key}`}
              label={`Sample prompt ${index + 1}`}
              value={prompt.value}
              onChange={(value) =>
                onChange(
                  prompts.map((p) =>
                    p.key === prompt.key ? { ...p, value } : p,
                  ),
                )
              }
            />
            <div className="sample-prompt-actions">
              <button
                type="button"
                className="secondary"
                disabled={index === 0}
                aria-label={`Move sample prompt ${index + 1} up`}
                onClick={() => move(index, -1)}
              >
                ↑
              </button>
              <button
                type="button"
                className="secondary"
                disabled={index === prompts.length - 1}
                aria-label={`Move sample prompt ${index + 1} down`}
                onClick={() => move(index, 1)}
              >
                ↓
              </button>
              <button
                type="button"
                className="secondary"
                onClick={() =>
                  onChange(prompts.filter((p) => p.key !== prompt.key))
                }
              >
                Remove
              </button>
            </div>
          </li>
        ))}
      </ol>
      <button
        id={`${id}-add-sample-prompt`}
        type="button"
        className="secondary"
        disabled={prompts.length >= 50}
        onClick={() => onChange([...prompts, newSamplePromptDraft()])}
      >
        Add sample prompt
      </button>
    </>
  );
}

// Launch form: read a skill's sample prompts and add one to the instructions.
export function SamplePrompts({
  id,
  prompts,
  instructions,
  onAdd,
  disabled,
}: {
  id: string;
  prompts: string[];
  instructions: string;
  onAdd: (instructions: string) => void;
  disabled?: boolean;
}) {
  if (prompts.length === 0) return null;
  return (
    <section className="sample-prompts" aria-labelledby={`${id}-title`}>
      <h3 id={`${id}-title`}>Sample prompts</h3>
      <ol className="sample-prompt-list">
        {prompts.map((prompt, index) => {
          const text = samplePromptText(prompt);
          const combined = instructions.trim()
            ? `${instructions.trimEnd()}\n\n${text}`
            : text;
          // Matches the instructions textarea's maxLength.
          const tooLong = combined.length > MAX_INSTRUCTIONS;
          return (
            <li key={index}>
              <RichPrompt
                id={`${id}-prompt-${index}`}
                label={`Sample prompt ${index + 1}`}
                value={prompt}
              />
              <div className="sample-prompt-actions">
                <button
                  id={`${id}-add-${index}`}
                  type="button"
                  className="secondary"
                  disabled={disabled || !text || tooLong}
                  title={
                    tooLong
                      ? "Too long to add: additional instructions allow 10,000 characters."
                      : "Add this prompt's text to the additional instructions"
                  }
                  onClick={() => onAdd(combined)}
                >
                  Add
                </button>
              </div>
            </li>
          );
        })}
      </ol>
    </section>
  );
}
