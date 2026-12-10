import { routePath } from "./routes";
import { sessionTypes } from "./new_session_menu";
import {
  useSessionSnapshot as useRuns,
  workspaceSessionsKey,
} from "./workspace_sessions";
import React, { useEffect, useMemo, useRef, useState } from "react";
import { WorkspaceContextHeader } from "./workspace_context";
import {
  missingFields,
  skillKeyOf,
  useSkillDefinitions,
  type ActionKind,
  type SkillOption,
  type SkillValue,
  type SkillValues,
} from "./skills";
import { SkillFields } from "./skill_fields";
import { createPortal } from "react-dom";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { rpc, headers, unwrap, type Dashboard } from "./api";

type DirectoryLabel = Pick<
  Dashboard["directories"][number],
  "id" | "title" | "path" | "prUrl"
> &
  Partial<Pick<Dashboard["directories"][number], "branch" | "repositoryId">>;
type TicketLabel = Pick<Dashboard["tickets"][number], "identifier" | "url"> & {
  title?: string | null;
};
import { AdditionalInstructions } from "./additional_instructions";
import { SamplePrompts } from "./sample_prompts";
import { WorkspaceTerminals } from "./workspace_terminals";
import { ModelPicker } from "./models";
import {
  harnessesKey,
  harnessLabel,
  useHarnesses,
  type Harness,
} from "./harnesses";

type LaunchDetails = {
  // A harness with no default model has none until the user picks one.
  profile: { model: string | null; effort: string };
  // The user's last fullscreen choice for this harness.
  fullscreen: boolean;
  // Plain agents: the shared prompt they start with.
  prompt?: string;
  // Skills: workspace values and the form's starting values.
  context?: Record<string, string | null>;
  defaults?: SkillValues;
  // Options of fields that read them from the checkout; null when unreadable.
  options?: Record<string, SkillOption[] | null>;
  // Workspace values or options that could not be read.
  warnings?: string[];
};
export type Run = {
  id: string;
  session_id: string;
  work_item_id: string | null;
  directory_id: string;
  ticket: TicketLabel | null;
  reservation_id: string | null;
  name?: string | null;
  color?: string | null;
  status: string;
  skill: string;
  // The harness key.
  agent: string;
  model: string;
  effort: string;
  yolo: boolean;
  closed: boolean;
  error?: string;
  inserted_at: string;
  attach_command: string;
  tmux_name: string;
  tmux_socket: string;
  inputs: {
    additional_prompt?: string;
    pr_url?: string;
    branch: string;
    // Skill runs, and the label older runs lack.
    skill_key?: string;
    label?: string;
    values?: SkillValues;
    arguments?: string;
  };
};
async function action<T>(
  operation:
    | "skill_details"
    | "preview_skill"
    | "preview_command"
    | "start_skill"
    | "harness_details"
    | "start_harness"
    | "list"
    | "retry"
    | "attach"
    | "stop",
  params: Record<string, unknown> = {},
): Promise<T> {
  return (await unwrap(
    rpc.agentAction({ headers: headers(), input: { operation, params } }),
  )) as T;
}

export function AgentActions({
  workItemId,
  ticket,
  repository,
  directory,
  disabled = false,
  onReserve,
  onUnreserve,
}: {
  workItemId?: string | null;
  ticket?: TicketLabel;
  repository: string;
  directory: DirectoryLabel;
  disabled?: boolean;
  // A Reserve button, when the directory has no ticket and can take one.
  onReserve?: () => void;
  // An Unreserve button, when the directory is reserved for a ticket.
  onUnreserve?: () => void;
}) {
  const runs = useRuns();
  const skills = useSkillDefinitions();
  const harnesses = useHarnesses();
  const [launch, setLaunch] = useState<{
    kind: ActionKind;
    sequence: number;
  } | null>(null);
  const [terminalsOpen, setTerminalsOpen] = useState(false);
  const agentUnavailable = disabled || runs.isPending || runs.isError;
  return (
    <>
      {/* Reserve or Unreserve, then the Sessions button, sit above the New
          session menu, which ends the column. */}
      {onUnreserve ? (
        <button
          id={`unreserve-${workItemId || directory.id}`}
          type="button"
          className="secondary small"
          onClick={onUnreserve}
        >
          Unreserve
        </button>
      ) : (
        onReserve && (
          <button
            id={`reserve-${directory.id}`}
            type="button"
            className="secondary small"
            onClick={onReserve}
          >
            Reserve
          </button>
        )
      )}
      {runs.isError && <small role="status">Agent sessions unavailable</small>}
      <WorkspaceTerminals
        workItemId={workItemId}
        repository={repository}
        directory={directory}
        ticket={ticket}
        openNew={terminalsOpen}
        launch={launch}
        onClose={() => setTerminalsOpen(false)}
        disabled={disabled}
      />
      <select
        id={`agent-actions-${workItemId || directory.id}`}
        aria-label={`New session for ${directory.title || directory.path}`}
        value=""
        disabled={disabled}
        onChange={(event) => {
          if (event.target.value === "shell") {
            setTerminalsOpen(true);
            return;
          }
          const kind = event.target.value as ActionKind;
          setLaunch((previous) => ({
            kind,
            sequence: (previous?.sequence || 0) + 1,
          }));
        }}
      >
        <option value="">New session…</option>
        {sessionTypes({ harnesses: harnesses.data, skills: skills.data }).map(
          (type) => (
            <option
              key={type.id}
              value={type.id}
              title={type.disabledReason}
              disabled={
                type.id === "shell"
                  ? disabled
                  : !!type.disabledReason || agentUnavailable
              }
            >
              {type.label}
            </option>
          ),
        )}
      </select>
    </>
  );
}

type AgentDialogProps = {
  workItemId?: string | null;
  ticket?: TicketLabel;
  repository: string;
  directory: DirectoryLabel;
  kind: ActionKind;
  close: () => void;
  // The started session opens in the terminal panel.
  onStarted: (run: Run) => void;
};

// Retry and the last run error for an agent session in the terminal panel.
export function AgentSessionActions({ sessionId }: { sessionId: string }) {
  const cache = useQueryClient();
  const runs = useRuns();
  const harnesses = useHarnesses();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const run = runs.data?.runs.find((r) => r.session_id === sessionId);
  if (!run || run.closed) return null;
  // Only some harnesses can restart in place; for others, start a new session.
  const harness = harnesses.data?.find((h) => h.key === run.agent);
  if (!harness?.capabilities.retry) return null;
  const label = harness.label;
  const preparing = ["starting", "resetting"].includes(run.status);
  async function retry() {
    if (!run) return;
    setBusy(true);
    setError("");
    try {
      await action<Run>("retry", {
        session_id: run.session_id,
        additional_prompt: run.inputs.additional_prompt ?? "",
      });
      void cache.invalidateQueries({ queryKey: workspaceSessionsKey });
    } catch (e) {
      setError(
        e instanceof Error && e.message
          ? e.message
          : `Could not complete the ${label} action. Try again.`,
      );
    } finally {
      setBusy(false);
    }
  }
  return (
    <section className="terminal-session-settings">
      <div>
        <h3>Session actions</h3>
        <p>Start this action again in the current workspace.</p>
        {(error || run.error) && (
          <p className="agent-error" role="alert">
            {error || run.error}
          </p>
        )}
      </div>
      <button
        id={`retry-${run.session_id}`}
        className="secondary"
        aria-busy={busy || preparing}
        disabled={busy || preparing}
        onClick={retry}
      >
        {preparing
          ? "Preparing action…"
          : run.skill === "plain"
            ? "Restart conversation"
            : `Retry ${run.inputs.label ?? "action"}`}
      </button>
    </section>
  );
}

// The harnesses a skill can run on: enabled, able to run skills, and on its
// "Runs on" list when it has one.
const skillHarnesses = (
  harnesses: Harness[] | undefined,
  allowed: string[] = [],
) =>
  (harnesses ?? []).filter(
    (h) =>
      h.enabled &&
      h.capabilities.skills &&
      (allowed.length === 0 || allowed.includes(h.key)),
  );

// Where the last harness used is kept: per skill, and once for plain sessions.
const lastHarnessKey = (skillKey: string | null) =>
  skillKey ? `minions.skill-harness.${skillKey}` : "minions.session-harness";

function storedHarness(skillKey: string | null): string | null {
  try {
    return localStorage.getItem(lastHarnessKey(skillKey));
  } catch {
    return null;
  }
}

// Launch form for a plain harness session and for skills, which run on any harness
// that can run skills.
export function AgentDialog({
  workItemId,
  ticket,
  directory,
  kind,
  close,
  onStarted,
}: AgentDialogProps) {
  const cache = useQueryClient();
  const skillKey = skillKeyOf(kind);
  const skills = useSkillDefinitions();
  const definition = skillKey
    ? skills.data?.find((skill) => skill.key === skillKey)
    : undefined;
  const harnesses = useHarnesses();
  // A plain session runs on any enabled harness whose CLI is installed.
  const choices = skillKey
    ? skillHarnesses(harnesses.data, definition?.harnesses)
    : (harnesses.data ?? []).filter((h) => h.enabled && h.installed);
  // The last harness used here, else the first by position.
  const [chosenAgent, setChosenAgent] = useState<string | null>(() =>
    storedHarness(skillKey),
  );
  const agent: string =
    (choices.find((h) => h.key === chosenAgent) ?? choices[0])?.key ?? "";
  const harness = harnesses.data?.find((h) => h.key === agent);
  const agentName = harnessLabel(harnesses.data, agent);
  const title = skillKey ? (definition?.label ?? "Skill") : "Harness";
  // Each harness has its own configured model, effort and fullscreen choice.
  const chooseAgent = (key: string) => {
    setChosenAgent(key);
    setModel(null);
    setEffort(null);
    setFullscreen(null);
  };
  // Plain agents start in the directory itself, not on its reserved work item.
  const target =
    skillKey && workItemId
      ? { work_item_id: workItemId }
      : { directory_id: directory.id };
  const details = useQuery({
    queryKey: ["agent-launch", kind, agent, workItemId, directory.id],
    queryFn: () =>
      action<LaunchDetails>(skillKey ? "skill_details" : "harness_details", {
        ...target,
        key: skillKey,
        harness: agent,
      }),
    enabled: !!agent,
  });
  const [edited, setEdited] = useState<SkillValues>({});
  const values: SkillValues = { ...(details.data?.defaults ?? {}), ...edited };
  const setValue = (name: string, value: SkillValue) =>
    setEdited((previous) => ({ ...previous, [name]: value }));
  const dynamicOptions = details.data?.options;
  const fields = useMemo(
    () =>
      (definition?.fields ?? []).map((field) =>
        field.optionsFrom
          ? { ...field, options: dynamicOptions?.[field.name] ?? [] }
          : field,
      ),
    [definition, dynamicOptions],
  );
  const missing = missingFields(fields, values);
  const [model, setModel] = useState<string | null>(null);
  const [effort, setEffort] = useState<string | null>(null);
  const [yolo, setYolo] = useState(false);
  // Each agent remembers its own choice, so a harness switch resets it.
  const [fullscreen, setFullscreen] = useState<boolean | null>(null);
  const instructionsKey = `minions.skill-instructions.${skillKey}.${workItemId || directory.id}`;
  const [additionalPrompt, setAdditionalPrompt] = useState<string | null>(
    () => {
      if (!skillKey) return null;
      try {
        return localStorage.getItem(instructionsKey);
      } catch {
        return null;
      }
    },
  );
  useEffect(() => {
    if (!skillKey || additionalPrompt === null) return;
    try {
      if (additionalPrompt)
        localStorage.setItem(instructionsKey, additionalPrompt);
      else localStorage.removeItem(instructionsKey);
    } catch {
      /* Instructions remain editable if browser storage is unavailable. */
    }
  }, [skillKey, instructionsKey, additionalPrompt]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const errorRef = useRef<HTMLParagraphElement>(null);
  const loadError =
    (skillKey && skills.isSuccess && !definition
      ? "This skill no longer exists. Close this panel and choose another."
      : "") ||
    (skillKey && definition && harnesses.isSuccess && choices.length === 0
      ? "No enabled harness runs this skill. Check its Runs on list in Settings → Skills."
      : "") ||
    (!skillKey && harnesses.isSuccess && choices.length === 0
      ? "No enabled harness is installed. Check Settings → Harnesses."
      : "") ||
    (details.isError
      ? details.error.message ||
        `Could not load ${agentName} launch options. Close and reopen this panel to try again.`
      : "");
  const visibleError = error || loadError;
  useEffect(() => {
    if (!visibleError) return;
    errorRef.current?.focus();
    errorRef.current?.scrollIntoView({ block: "nearest" });
  }, [visibleError]);
  const dialog = useRef<HTMLDivElement>(null);
  // The Preview button asks for the command the form's current settings would
  // run, then shows it.
  const previewDialog = useRef<HTMLDialogElement>(null);
  const preview = useMutation({
    mutationFn: () =>
      action<{ command: string; typed: string }>(
        "preview_command",
        launchParams(),
      ),
  });
  const showPreview = () => {
    preview.mutate();
    previewDialog.current?.showModal();
  };
  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    dialog.current?.focus();
    const handle = (event: KeyboardEvent) => {
      // The open preview handles its own Escape and focus.
      if (previewDialog.current?.open) return;
      if (event.key === "Escape") close();
      if (event.key === "Tab" && dialog.current) {
        const elements = Array.from(
          dialog.current.querySelectorAll<HTMLElement>(
            'summary:not([aria-disabled="true"]), button:not(:disabled), select:not(:disabled), input:not(:disabled), a[href], textarea, [tabindex="0"]',
          ),
        ).filter((el) => el.getClientRects().length > 0);
        const first = elements[0],
          last = elements[elements.length - 1];
        if (
          event.shiftKey &&
          (document.activeElement === first ||
            document.activeElement === dialog.current)
        ) {
          event.preventDefault();
          last?.focus();
        } else if (!event.shiftKey && document.activeElement === last) {
          event.preventDefault();
          first?.focus();
        }
      }
    };
    document.addEventListener("keydown", handle);
    return () => {
      document.removeEventListener("keydown", handle);
      previous?.focus();
    };
  }, []);
  const ready = !!details.data && !!harness && (!skillKey || !!definition);
  // A harness that can't run inline always runs fullscreen.
  const inline = harness?.capabilities.inline ?? true;
  // What Start sends, and what Preview describes.
  const launchParams = () => ({
    ...target,
    ...(skillKey ? { key: skillKey, values } : {}),
    harness: agent,
    model: (model ?? details.data?.profile.model)?.trim(),
    effort: effort ?? details.data?.profile.effort,
    yolo,
    fullscreen: fullscreen ?? details.data?.fullscreen ?? false,
    additional_prompt: additionalPrompt || "",
  });
  async function start(event: React.FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      const result = await action<Run>(
        skillKey ? "start_skill" : "start_harness",
        launchParams(),
      );
      void cache.invalidateQueries({ queryKey: workspaceSessionsKey });
      // The next launch prefills the fullscreen choice just saved.
      void cache.invalidateQueries({ queryKey: ["agent-launch"] });
      // A newly entered model joins the list.
      void cache.invalidateQueries({ queryKey: harnessesKey });
      try {
        localStorage.setItem(lastHarnessKey(skillKey), agent);
      } catch {
        /* The dialog then opens on the first harness next time. */
      }
      onStarted(result);
    } catch (e) {
      setError(
        e instanceof Error && e.message
          ? e.message
          : `Could not complete the ${agentName} action. Try again.`,
      );
    } finally {
      setBusy(false);
    }
  }
  const formId = `${skillKey ?? kind}-form-${workItemId || directory.id}`;
  return createPortal(
    <div className="app-shell agent-overlay">
      <div
        ref={dialog}
        role="dialog"
        aria-modal="true"
        aria-labelledby="agent-dialog-title"
        tabIndex={-1}
        className="agent-dialog agent-dialog-launch"
      >
        <header className="agent-heading">
          <div>
            <h2 id="agent-dialog-title">{title}</h2>
            <WorkspaceContextHeader
              showPath={false}
              directory={directory}
              ticket={ticket}
              prUrl={directory.prUrl}
            />
          </div>
          <div className="agent-heading-actions">
            <button
              className="close-x"
              onClick={close}
              aria-label="Close agent panel"
              title="Close agent panel"
            >
              ×
            </button>
          </div>
        </header>
        <form id={formId} onSubmit={start} className="agent-form">
          {definition?.description && <p>{definition.description}</p>}
          {details.data?.warnings?.map((warning) => (
            <p key={warning} className="skill-warning" role="status">
              {warning}
            </p>
          ))}
          {definition && details.data && (
            <SkillFields
              idPrefix={`skill-field-${definition.key}`}
              fields={fields}
              values={values}
              onChange={setValue}
              disabled={busy}
            />
          )}
          <fieldset
            className="agent-run-settings agent-run-settings-plain"
            disabled={busy || !ready}
          >
            {/* The harness last started here is chosen next time. */}
            <fieldset className="agent-harness-group">
              <legend>Harness (Saved)</legend>
              {choices.length === 1 && (
                <p id={`agent-harness-${formId}`}>
                  Runs on <strong>{choices[0].label}</strong>
                </p>
              )}
              {choices.length > 1 && (
                <div className="agent-review-mode agent-choice">
                  {[...choices]
                    .sort((a, b) => a.label.localeCompare(b.label))
                    .map((choice) => (
                      <label key={choice.key}>
                        <input
                          type="radio"
                          id={`agent-${choice.key}-${formId}`}
                          name={`agent-${formId}`}
                          checked={agent === choice.key}
                          onChange={() => chooseAgent(choice.key)}
                        />{" "}
                        {choice.label}
                      </label>
                    ))}
                </div>
              )}
            </fieldset>
            <label>
              {/* A skill's launch saves its model and effort; a plain session's doesn't. */}
              Model{skillKey && " (Saved)"}
              <ModelPicker
                // A harness switch resets "Other…" along with the model.
                key={agent}
                id={`agent-model-${formId}`}
                harnessKey={agent}
                value={(model ?? details.data?.profile.model) || ""}
                onChange={setModel}
              />
            </label>
            <label>
              Reasoning effort{skillKey && " (Saved)"}
              <select
                aria-label="Reasoning effort"
                value={(effort ?? details.data?.profile.effort) || ""}
                onChange={(event) => setEffort(event.target.value)}
              >
                {(harness?.efforts ?? []).map((value) => (
                  <option key={value}>{value}</option>
                ))}
              </select>
            </label>
            <label className={`agent-yolo-toggle ${yolo ? "yolo-on" : ""}`}>
              <input
                type="checkbox"
                checked={yolo}
                onChange={(event) => setYolo(event.target.checked)}
              />{" "}
              YOLO
            </label>
            <small>
              YOLO disables approval prompts and sandbox restrictions for this
              run.
            </small>
            {inline && (
              <>
                <label
                  className="agent-yolo-toggle"
                  title={`Fullscreen: ${agentName} takes over the whole terminal and handles the mouse itself, so you can click its menus and question options. Its conversation stays out of the terminal's scrollback, so you scroll inside ${agentName} instead.\n\nOff (inline): ${agentName}'s output flows into the terminal's scrollback, so the history menu and text selection work, but clicks don't reach its menus.`}
                >
                  <input
                    type="checkbox"
                    id={`agent-fullscreen-${formId}`}
                    checked={fullscreen ?? details.data?.fullscreen ?? false}
                    onChange={(event) => setFullscreen(event.target.checked)}
                  />{" "}
                  Fullscreen (Saved)
                </label>
                <small>
                  Clickable question options; scroll inside {agentName} instead
                  of the terminal&apos;s history.
                </small>
              </>
            )}
          </fieldset>
          {details.isPending && <p role="status">Loading harness settings…</p>}
          <SamplePrompts
            id={`sample-prompts-${formId}`}
            prompts={definition?.samplePrompts ?? []}
            instructions={additionalPrompt || ""}
            onAdd={setAdditionalPrompt}
            disabled={busy}
          />
          <AdditionalInstructions
            id={`additional-instructions-${formId}`}
            value={additionalPrompt || ""}
            onChange={setAdditionalPrompt}
            disabled={busy}
            saved={!!skillKey}
          />
          <footer className="agent-footer">
            {visibleError && (
              <p
                ref={errorRef}
                id={`agent-launch-error-${formId}`}
                tabIndex={-1}
                className="agent-error agent-launch-error"
                role="alert"
              >
                {visibleError}
              </p>
            )}
            {/* A new tab, so the form keeps what's been entered. */}
            <a
              id={`prompt-settings-${formId}`}
              className="external-link agent-footer-aside"
              href={routePath({ view: "settings", tab: "prompt" })}
              target="_blank"
              rel="noreferrer"
              data-tooltip="Open Settings → Prompts in a new tab"
            >
              Prompt settings <span aria-hidden="true">↗</span>
            </a>
            <button type="button" className="secondary" onClick={close}>
              Cancel
            </button>
            <button
              id={`launch-preview-${formId}`}
              type="button"
              className="secondary"
              aria-haspopup="dialog"
              title="Show the command this will run"
              disabled={busy || !ready || missing.length > 0}
              onClick={showPreview}
            >
              Preview
            </button>
            <button
              type="submit"
              className={yolo ? "danger" : "start"}
              aria-describedby={
                visibleError ? `agent-launch-error-${formId}` : undefined
              }
              title={
                missing.length
                  ? `Fill in ${missing.map((field) => field.label).join(", ")}.`
                  : undefined
              }
              aria-busy={busy}
              disabled={busy || !ready || missing.length > 0}
            >
              {busy ? "Starting…" : yolo ? "YOLO" : "Start"}
            </button>
          </footer>
        </form>
        {/* Outside the form, so its Close never submits the launch. */}
        <dialog
          ref={previewDialog}
          className="launch-preview-dialog"
          aria-labelledby={`launch-preview-title-${formId}`}
        >
          <h3 id={`launch-preview-title-${formId}`}>Command</h3>
          {preview.isPending && <p role="status">Loading…</p>}
          {preview.isError && (
            <p className="error" role="alert">
              {preview.error.message || "Could not build the command."}
            </p>
          )}
          {preview.isSuccess && (
            <>
              <pre className="launch-preview">{preview.data.command}</pre>
              {preview.data.typed && (
                <>
                  <p>Then typed into {agentName}:</p>
                  <pre className="launch-preview">{preview.data.typed}</pre>
                </>
              )}
            </>
          )}
          <div className="dialog-footer">
            <button
              type="button"
              className="secondary"
              onClick={() => previewDialog.current?.close()}
            >
              Close
            </button>
          </div>
        </dialog>
      </div>
    </div>,
    document.body,
  );
}
