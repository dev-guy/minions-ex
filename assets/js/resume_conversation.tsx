import React, { useState } from "react";
import { headers, rpc, unwrap } from "./api";
import type { Run } from "./agent_actions";
import { harnessLabel, useHarnesses } from "./harnesses";
import { ModelPicker } from "./models";

export type Conversation = Pick<
  Run,
  "session_id" | "name" | "ticket" | "status"
> & {
  kind: "agent" | "shell";
  agent: string | null;
  model: string | null;
  effort: string | null;
  yolo: boolean;
  branch: string | null;
  last_interaction_at: string;
  conversation_action: string;
};

export type ResumeSettings = { model: string; effort: string; yolo: boolean };

// Why a conversation can neither open nor resume, by its conversation_action.
export const unavailable: Record<string, string> = {
  missing_id: "No recorded conversation ID",
  unknown_branch: "Original branch unknown",
  directory_removed: "Directory removed",
  harness_unavailable: "Harness is disabled or not installed",
  unsupported: "This harness does not support resume here",
  starting: "Terminal is still starting",
};

export async function agentAction<T>(
  operation: string,
  params: Record<string, unknown>,
) {
  return (await unwrap(
    rpc.agentAction({ headers: headers(), input: { operation, params } }),
  )) as T;
}

// Asks for a resumed conversation's model, reasoning effort and YOLO mode, which
// start as the previous run's. Mount it once the harnesses have loaded.
export function ResumeForm({
  id,
  row,
  pending,
  error,
  blocked,
  onCancel,
  onSubmit,
}: {
  id: string;
  row: Conversation;
  pending: boolean;
  error?: string;
  // Why resuming can't start yet, shown in place of the hint.
  blocked?: string;
  onCancel: () => void;
  onSubmit: (settings: ResumeSettings) => void;
}) {
  const harnesses = useHarnesses().data;
  const harness = harnesses?.find((h) => h.key === row.agent);
  const [settings, setSettings] = useState<ResumeSettings>(() => ({
    model: row.model || harness?.defaultModel || "",
    effort:
      row.effort && harness?.efforts.includes(row.effort)
        ? row.effort
        : harness?.defaultEffort || "",
    yolo: row.yolo,
  }));
  return (
    <form
      id={`resume-conversation-${id}`}
      onSubmit={(event) => {
        event.preventDefault();
        onSubmit(settings);
      }}
    >
      <p>
        Resume{" "}
        <strong>{row.name || harnessLabel(harnesses, row.agent || "")}</strong>{" "}
        with these settings.
      </p>
      <fieldset className="agent-run-settings" disabled={pending}>
        <legend>Run settings</legend>
        <label>
          Model
          <ModelPicker
            id={`resume-model-${id}`}
            harnessKey={row.agent || ""}
            value={settings.model}
            onChange={(model) => setSettings({ ...settings, model })}
          />
        </label>
        <label>
          Reasoning effort
          <select
            id={`resume-effort-${id}`}
            aria-label="Reasoning effort"
            value={settings.effort}
            onChange={(event) =>
              setSettings({ ...settings, effort: event.target.value })
            }
          >
            {(harness?.efforts ?? []).map((value) => (
              <option key={value}>{value}</option>
            ))}
          </select>
        </label>
        <label
          className={`agent-yolo-toggle ${settings.yolo ? "yolo-on" : ""}`}
        >
          <input
            id={`resume-yolo-${id}`}
            type="checkbox"
            checked={settings.yolo}
            onChange={(event) =>
              setSettings({ ...settings, yolo: event.target.checked })
            }
          />{" "}
          YOLO
        </label>
        {settings.yolo ? (
          <small className="yolo-warning" role="status">
            YOLO mode is on: this conversation resumes with no approval prompts
            and no sandbox restrictions.
          </small>
        ) : (
          <small>
            These start as the previous run's settings. YOLO disables approval
            prompts and sandbox restrictions for this run.
          </small>
        )}
      </fieldset>
      {blocked && <p className="muted">{blocked}</p>}
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      <div className="dialog-footer">
        <button
          id={`resume-cancel-${id}`}
          type="button"
          className="secondary"
          disabled={pending}
          onClick={onCancel}
        >
          Cancel
        </button>
        <button
          id={`resume-submit-${id}`}
          type="submit"
          className={settings.yolo ? "danger" : "start"}
          disabled={pending || !settings.model || !!blocked}
        >
          {pending ? "Resuming…" : settings.yolo ? "YOLO" : "Resume"}
        </button>
      </div>
    </form>
  );
}
