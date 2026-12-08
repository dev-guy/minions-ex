import React, { useEffect, useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import Quill from "quill";
import { headers, rpc, unwrap } from "./api";
import { useHarnesses } from "./harnesses";
import { harnessList } from "./harness_label";

export function PromptSettings() {
  const cache = useQueryClient();
  const settings = useQuery({
    queryKey: ["prompt-settings"],
    queryFn: () => unwrap(rpc.promptSettings({ headers: headers() })),
    staleTime: Infinity,
  });

  if (settings.isPending) return <p role="status">Loading prompt…</p>;
  if (settings.isError)
    return (
      <div role="alert">
        Could not load the prompt.{" "}
        <button onClick={() => void settings.refetch()}>Retry</button>
      </div>
    );

  return (
    <>
      <PromptEditor
        initialPrompt={settings.data.prompt}
        onSaved={(prompt) =>
          cache.setQueryData(["prompt-settings"], { ...settings.data, prompt })
        }
      />
      <PrAssessmentEditor
        initialPrompt={settings.data.pr_assessment_prompt}
        defaultPrompt={settings.data.pr_assessment_default}
        onSaved={(prompt) =>
          cache.setQueryData(["prompt-settings"], {
            ...settings.data,
            pr_assessment_prompt: prompt,
          })
        }
      />
    </>
  );
}

// The instructions the PR health check's agent follows to judge review feedback.
// The app supplies the evidence, output format and safety rules around them.
function PrAssessmentEditor({
  initialPrompt,
  defaultPrompt,
  onSaved,
}: {
  initialPrompt: string;
  defaultPrompt: string;
  onSaved: (prompt: string) => void;
}) {
  const agents = harnessList(useHarnesses().data) || "the agent";
  const host = useRef<HTMLDivElement>(null);
  const editor = useRef<Quill | null>(null);
  const [prompt, setPrompt] = useState(initialPrompt);
  const [saved, setSaved] = useState(initialPrompt);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    if (!host.current) return;
    const container = document.createElement("div");
    host.current.append(container);
    const quill = new Quill(container, {
      theme: "snow",
      modules: { toolbar: false },
      formats: [],
      placeholder:
        "How the agent should assess a pull request's review feedback…",
    });
    editor.current = quill;
    quill.root.setAttribute("role", "textbox");
    quill.root.setAttribute("aria-multiline", "true");
    quill.root.setAttribute("aria-labelledby", "pr-assessment-label");
    quill.root.setAttribute("aria-describedby", "pr-assessment-help");
    quill.root.id = "pr-assessment-editor";
    quill.setText(initialPrompt);
    const changed = () => {
      setPrompt(quill.getText().slice(0, -1));
      setNotice("");
      setError("");
    };
    quill.on("text-change", changed);
    return () => {
      quill.off("text-change", changed);
      editor.current = null;
      container.remove();
    };
  }, [initialPrompt]);

  useEffect(() => {
    editor.current?.enable(!saving);
  }, [saving]);

  // Set apart from the editor, so the list can change without recreating it.
  useEffect(() => {
    editor.current?.root.setAttribute(
      "data-placeholder",
      `Instructions to send to ${agents} on every session…`,
    );
  }, [agents, initialPrompt]);

  const length = prompt.trim().length;
  const invalid = length === 0 || length > 10_000;
  return (
    <section className="panel prompt-settings" id="pr-assessment-settings">
      <h2 id="pr-assessment-label">Pull Request Assessment</h2>
      <p id="pr-assessment-help" className="muted">
        How the PR health check's agent judges review feedback: what counts as
        accounted for, uncertain or outstanding, how to write the report, and
        who counts as a reviewer. The application supplies the PR evidence, the
        output format, and the read-only safety rules, so they don't belong
        here. Saving applies to checks started afterward.
      </p>
      <form
        id="pr-assessment-form"
        onSubmit={async (event) => {
          event.preventDefault();
          if (invalid || saving) return;
          setSaving(true);
          setNotice("");
          setError("");
          try {
            const result = await unwrap(
              rpc.updatePrAssessmentPrompt({
                headers: headers(),
                input: { prompt },
              }),
            );
            setSaved(result.pr_assessment_prompt);
            onSaved(result.pr_assessment_prompt);
            setPrompt(result.pr_assessment_prompt);
            editor.current?.setText(result.pr_assessment_prompt);
            setNotice("Pull Request Assessment saved");
          } catch (failure) {
            setError(
              failure instanceof Error
                ? failure.message
                : "Could not save the prompt",
            );
          } finally {
            setSaving(false);
          }
        }}
      >
        <div ref={host} className="prompt-editor-host" />
        <p className="muted">
          {length.toLocaleString()} / 10,000 characters
          {prompt !== saved ? " · Unsaved changes" : ""}
        </p>
        <div className="actions">
          <button
            id="save-pr-assessment"
            type="submit"
            aria-busy={saving}
            disabled={saving || invalid || prompt === saved}
          >
            {saving ? "Saving…" : "Save prompt"}
          </button>
          <button
            id="revert-pr-assessment"
            type="button"
            className="secondary"
            aria-busy={saving}
            disabled={saving || prompt === saved}
            onClick={() => editor.current?.setText(saved)}
          >
            Revert
          </button>
          <button
            id="restore-default-pr-assessment"
            type="button"
            className="secondary"
            disabled={saving || prompt.trim() === defaultPrompt.trim()}
            title="Load the built-in prompt into the editor; Save prompt keeps it"
            onClick={() => editor.current?.setText(defaultPrompt.trim())}
          >
            Restore default
          </button>
        </div>
        {invalid && (
          <p role="alert">
            Enter a prompt of 1 to 10,000 characters. An empty prompt can't
            assess anything.
          </p>
        )}
        {error && <p role="alert">{error}</p>}
        {notice && <p role="status">{notice}</p>}
      </form>
    </section>
  );
}

function PromptEditor({
  initialPrompt,
  onSaved,
}: {
  initialPrompt: string;
  onSaved: (prompt: string) => void;
}) {
  const agents = harnessList(useHarnesses().data) || "the agent";
  const host = useRef<HTMLDivElement>(null);
  const editor = useRef<Quill | null>(null);
  const [prompt, setPrompt] = useState(initialPrompt);
  const [saved, setSaved] = useState(initialPrompt);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    if (!host.current) return;
    const container = document.createElement("div");
    host.current.append(container);
    const quill = new Quill(container, {
      theme: "snow",
      modules: { toolbar: false },
      formats: [],
    });
    editor.current = quill;
    quill.root.setAttribute("role", "textbox");
    quill.root.setAttribute("aria-multiline", "true");
    quill.root.setAttribute("aria-labelledby", "session-prompt-label");
    quill.root.setAttribute("aria-describedby", "session-prompt-help");
    quill.root.id = "session-prompt-editor";
    quill.setText(initialPrompt);
    const changed = () => {
      setPrompt(quill.getText().slice(0, -1));
      setNotice("");
      setError("");
    };
    quill.on("text-change", changed);
    return () => {
      quill.off("text-change", changed);
      editor.current = null;
      container.remove();
    };
  }, [initialPrompt]);

  useEffect(() => {
    editor.current?.enable(!saving);
  }, [saving]);

  // Set apart from the editor, so the list can change without recreating it.
  useEffect(() => {
    editor.current?.root.setAttribute(
      "data-placeholder",
      `Instructions to send to ${agents} on every session…`,
    );
  }, [agents, initialPrompt]);

  const invalid = Array.from(prompt.trim()).length > 10_000;
  return (
    <section className="panel prompt-settings">
      <h2 id="session-prompt-label">Session prompt</h2>
      <p id="session-prompt-help" className="muted">
        Shared instructions for every {agents} session, launch, and retry,
        except the PR health check. The agent receives these first, then any
        action instructions. Saving applies to future runs; active conversations
        keep their current instructions.
      </p>
      <form
        id="session-prompt-form"
        onSubmit={async (event) => {
          event.preventDefault();
          if (invalid || saving) return;
          setSaving(true);
          setNotice("");
          setError("");
          try {
            const result = await unwrap(
              rpc.updatePromptSettings({
                headers: headers(),
                input: { prompt },
              }),
            );
            setSaved(result.prompt);
            onSaved(result.prompt);
            setPrompt(result.prompt);
            editor.current?.setText(result.prompt);
            setNotice("Prompt saved");
          } catch (failure) {
            setError(
              failure instanceof Error
                ? failure.message
                : "Could not save the prompt",
            );
          } finally {
            setSaving(false);
          }
        }}
      >
        <div ref={host} className="prompt-editor-host" />
        <p className="muted">
          {Array.from(prompt.trim()).length.toLocaleString()} / 10,000
          characters{prompt !== saved ? " · Unsaved changes" : ""}
        </p>
        <div className="actions">
          <button
            id="save-codex-prompt"
            type="submit"
            aria-busy={saving}
            disabled={saving || invalid || prompt === saved}
          >
            {saving ? "Saving…" : "Save prompt"}
          </button>
          <button
            id="revert-codex-prompt"
            type="button"
            className="secondary"
            aria-busy={saving}
            disabled={saving || prompt === saved}
            onClick={() => editor.current?.setText(saved)}
          >
            Revert
          </button>
        </div>
        {invalid && (
          <p role="alert">Enter a prompt of 10,000 characters or fewer.</p>
        )}
        {error && <p role="alert">{error}</p>}
        {notice && <p role="status">{notice}</p>}
      </form>
    </section>
  );
}
