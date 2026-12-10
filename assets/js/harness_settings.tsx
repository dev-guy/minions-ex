import React, { useEffect, useRef, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { formatDateTime } from "./dates";
import { headers, rpc, unwrap } from "./api";
import {
  checkHarnessUsage,
  harnessesKey,
  harnessUsageKey,
  useHarnesses,
  useHarnessUsage,
  type Harness,
  type HarnessUsage,
} from "./harnesses";

// The chip palette; the CSS holds each token's colors.
const colors = ["amber", "blue", "teal", "violet", "rose", "slate"] as const;

type Changes = Partial<
  Pick<
    Harness,
    "label" | "executable" | "enabled" | "position" | "color" | "usageCommand"
  >
>;

async function configure(harness: Harness, input: Changes) {
  await unwrap(
    rpc.configureHarness({
      headers: headers(),
      identity: harness.id,
      input,
      fields: ["id"],
    }),
  );
}

// Settings → Harnesses: turn each agent CLI on or off, name it, color it, order
// it (the first is a new session's default), and point it at its program.
export function HarnessSettings() {
  const harnesses = useHarnesses();
  const usage = useHarnessUsage();
  const cache = useQueryClient();
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const list = harnesses.data ?? [];
  const refresh = () => cache.invalidateQueries({ queryKey: harnessesKey });

  // Swapping positions keeps every other harness where it is.
  const move = async (index: number, offset: -1 | 1) => {
    const a = list[index];
    const b = list[index + offset];
    if (!a || !b) return;
    setBusy(true);
    setError("");
    try {
      const [first, second] =
        a.position === b.position
          ? [index + offset + 1, index + 1]
          : [b.position, a.position];
      await configure(a, { position: first });
      await configure(b, { position: second });
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not reorder");
    } finally {
      await refresh();
      setBusy(false);
    }
  };

  return (
    <section className="panel settings-note" id="harness-settings">
      <h2>Harnesses</h2>
      <p className="muted">
        The agent CLIs minions starts. Turn each on or off, set its label, color
        and position (the first is a new session&apos;s default), and the
        program minions runs for it, in case yours isn&apos;t on the{" "}
        <code>PATH</code> under its usual name. Saving checks again whether it
        is installed.
      </p>
      {harnesses.isPending && <p role="status">Loading harnesses…</p>}
      {(harnesses.error || error) && (
        <p role="alert" className="error">
          {harnesses.error?.message || error}
        </p>
      )}
      {list.map((harness, index) => (
        <HarnessRow
          key={`${harness.id}-${harness.label}-${harness.executable}-${harness.enabled}-${harness.color}-${harness.usageCommand}`}
          harness={harness}
          usage={usage.data?.find((row) => row.id === harness.id)}
          first={index === 0}
          last={index === list.length - 1}
          busy={busy}
          onMove={(offset) => void move(index, offset)}
          onSaved={refresh}
        />
      ))}
    </section>
  );
}

function HarnessRow({
  harness,
  usage,
  first,
  last,
  busy,
  onMove,
  onSaved,
}: {
  harness: Harness;
  usage: HarnessUsage | undefined;
  first: boolean;
  last: boolean;
  busy: boolean;
  onMove: (offset: -1 | 1) => void;
  onSaved: () => Promise<void>;
}) {
  const [label, setLabel] = useState(harness.label);
  const [executable, setExecutable] = useState(harness.executable);
  const [enabled, setEnabled] = useState(harness.enabled);
  const [color, setColor] = useState(harness.color);
  const [usageCommand, setUsageCommand] = useState(harness.usageCommand);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const id = `harness-${harness.key}`;
  const dirty =
    label.trim() !== harness.label ||
    executable.trim() !== harness.executable ||
    enabled !== harness.enabled ||
    color !== harness.color ||
    usageCommand.trim() !== harness.usageCommand;

  const save = async (event: React.FormEvent) => {
    event.preventDefault();
    setSaving(true);
    setError("");
    try {
      await configure(harness, {
        label: label.trim(),
        executable: executable.trim(),
        enabled,
        color,
        usageCommand: usageCommand.trim(),
      });
      await onSaved();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not save");
    } finally {
      setSaving(false);
    }
  };

  return (
    <form
      id={id}
      className="agent-profile-group harness-row"
      onSubmit={save}
      aria-busy={saving}
    >
      <div className="harness-row-heading">
        <h3>
          <span className="harness-chip" data-color={harness.color}>
            {harness.label}
          </span>
        </h3>
        <span
          id={`${id}-installed`}
          className={harness.installed ? "muted" : "error"}
          role="status"
        >
          {harness.installed
            ? "Installed"
            : `Not found: install ${harness.executable} and restart minions`}
        </span>
        <span className="harness-row-order">
          <button
            type="button"
            id={`${id}-up`}
            className="secondary small"
            aria-label={`Move ${harness.label} up`}
            disabled={first || busy}
            onClick={() => onMove(-1)}
          >
            ↑
          </button>
          <button
            type="button"
            id={`${id}-down`}
            className="secondary small"
            aria-label={`Move ${harness.label} down`}
            disabled={last || busy}
            onClick={() => onMove(1)}
          >
            ↓
          </button>
        </span>
      </div>
      <fieldset className="agent-profile-fields" disabled={saving}>
        <label>
          Label
          <input
            id={`${id}-label`}
            required
            maxLength={40}
            value={label}
            onChange={(e) => setLabel(e.target.value)}
          />
        </label>
        <label>
          Program
          <input
            id={`${id}-executable`}
            required
            pattern="[^\s]{1,255}"
            value={executable}
            onChange={(e) => setExecutable(e.target.value)}
          />
        </label>
        <label>
          Color
          <select
            id={`${id}-color`}
            value={color}
            onChange={(e) => setColor(e.target.value)}
          >
            {colors.map((token) => (
              <option key={token} value={token}>
                {token}
              </option>
            ))}
          </select>
        </label>
        <label>
          Usage command
          <input
            id={`${id}-usage-command`}
            required
            maxLength={80}
            pattern="/\S.*"
            title="A command starting with /, such as /usage"
            value={usageCommand}
            onChange={(e) => setUsageCommand(e.target.value)}
          />
        </label>
        <label className="agent-yolo-toggle">
          <input
            id={`${id}-enabled`}
            type="checkbox"
            checked={enabled}
            onChange={(e) => setEnabled(e.target.checked)}
          />{" "}
          Enabled
        </label>
      </fieldset>
      <UsagePanel id={id} harness={harness} usage={usage} />
      {harness.adapter === "antigravity" && (
        <AntigravityInbox
          connected={harness.capabilities.inbox}
          onChanged={onSaved}
        />
      )}
      <dl className="harness-row-facts muted">
        <dt>Key</dt>
        <dd>
          <code>{harness.key}</code>
        </dd>
        <dt>Adapter</dt>
        <dd>
          <code>{harness.adapter}</code>
        </dd>
        <dt>Efforts</dt>
        <dd>{harness.efforts.join(", ")}</dd>
        <dt>Skill prefix</dt>
        <dd>
          <code>{harness.skillPrefix}</code>
        </dd>
      </dl>
      <div className="agent-profile-actions">
        {error && (
          <span className="error" role="alert">
            {error}
          </span>
        )}
        <button
          id={`${id}-save`}
          type="submit"
          disabled={
            saving ||
            !dirty ||
            !label.trim() ||
            !executable.trim() ||
            !usageCommand.trim()
          }
        >
          {saving ? "Saving…" : "Save"}
        </button>
      </div>
    </form>
  );
}

// What the harness's usage command last showed: its credits or limits in the
// current cycle and when they reset, in the CLI's own words.
function UsagePanel({
  id,
  harness,
  usage,
}: {
  id: string;
  harness: Harness;
  usage: HarnessUsage | undefined;
}) {
  const cache = useQueryClient();
  const [checking, setChecking] = useState(false);
  const [error, setError] = useState("");
  const text = usage?.usage ?? "";

  const check = async () => {
    setChecking(true);
    setError("");
    try {
      const checked = await checkHarnessUsage(harness.id);
      cache.setQueryData<HarnessUsage[]>(harnessUsageKey, (rows) =>
        rows?.map((row) => (row.id === checked.id ? checked : row)),
      );
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not check usage");
    } finally {
      setChecking(false);
    }
  };

  return (
    <div className="harness-usage" id={`${id}-usage-panel`}>
      <div className="harness-usage-heading">
        <label htmlFor={`${id}-usage`}>Usage</label>
        <span className="muted" id={`${id}-usage-checked`}>
          {checking
            ? `Running ${harness.usageCommand}…`
            : usage?.usageCheckedAt
              ? `Checked ${formatDateTime(usage.usageCheckedAt)}`
              : "Not checked yet"}
        </span>
        <button
          type="button"
          id={`${id}-usage-check`}
          className="secondary small"
          aria-busy={checking}
          disabled={checking || !harness.installed}
          title={`Start ${harness.label} and run ${harness.usageCommand}`}
          onClick={() => void check()}
        >
          {checking ? "Checking…" : "Check now"}
        </button>
      </div>
      <textarea
        id={`${id}-usage`}
        className="harness-usage-text"
        readOnly
        rows={Math.min(Math.max(text.split("\n").length, 3), 16)}
        value={text}
        placeholder={
          harness.enabled
            ? `Filled in by running ${harness.usageCommand} on the Refresh settings' schedule.`
            : `Checked on a schedule while ${harness.label} is enabled.`
        }
      />
      {(error || usage?.usageError) && (
        <p className="error" role="alert" id={`${id}-usage-error`}>
          {error ||
            `The last check failed${text ? "; this is the usage before it" : ""}: ${usage?.usageError}`}
        </p>
      )}
    </div>
  );
}

// Antigravity reads hooks only from its own configuration, so connecting writes a
// minions entry there; it applies to every Antigravity session until disconnected.
function AntigravityInbox({
  connected,
  onChanged,
}: {
  connected: boolean;
  onChanged: () => Promise<void>;
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [path, setPath] = useState("~/.gemini/config/hooks.json");
  const [confirming, setConfirming] = useState(false);
  const dialog = useRef<HTMLDialogElement>(null);

  const change = async (connect: boolean) => {
    setBusy(true);
    setError("");
    try {
      const result = (await unwrap(
        rpc.antigravityInbox({ headers: headers(), input: { connect } }),
      )) as { connected: boolean; path: string };
      setPath(result.path);
      await onChanged();
    } catch (e) {
      setError(
        e instanceof Error ? e.message : "Could not change the inbox hooks",
      );
    } finally {
      setBusy(false);
    }
  };

  useEffect(() => {
    if (confirming) dialog.current?.showModal();
    else dialog.current?.close();
  }, [confirming]);

  return (
    <div className="harness-inbox" id="harness-antigravity-inbox">
      <p className="muted">
        {connected ? (
          <>
            Connected: Antigravity&apos;s questions and finished turns reach the
            inbox. Its hooks are a <code>minions-inbox</code> entry in{" "}
            <code>{path}</code>.
          </>
        ) : (
          <>
            Antigravity reads hooks only from its own configuration. Connecting
            adds a <code>minions-inbox</code> entry to <code>{path}</code>,
            which runs for every Antigravity session; it ignores sessions
            minions didn&apos;t start.
          </>
        )}
      </p>
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {connected ? (
        <button
          type="button"
          id="harness-antigravity-disconnect"
          className="secondary"
          disabled={busy}
          onClick={() => setConfirming(true)}
        >
          {busy ? "Disconnecting…" : "Disconnect"}
        </button>
      ) : (
        <button
          type="button"
          id="harness-antigravity-connect"
          disabled={busy}
          onClick={() => void change(true)}
        >
          {busy ? "Connecting…" : "Connect to the inbox"}
        </button>
      )}
      <dialog
        ref={dialog}
        id="harness-antigravity-disconnect-dialog"
        onClose={() => setConfirming(false)}
      >
        <p>
          Remove minions&apos; entry from <code>{path}</code>?
          Antigravity&apos;s questions and finished turns stop reaching the
          inbox. Its other hooks stay.
        </p>
        <div className="dialog-footer">
          <button
            type="button"
            className="secondary"
            onClick={() => setConfirming(false)}
          >
            Cancel
          </button>
          <button
            type="button"
            className="danger"
            id="harness-antigravity-disconnect-confirm"
            onClick={() => {
              setConfirming(false);
              void change(false);
            }}
          >
            Disconnect
          </button>
        </div>
      </dialog>
    </div>
  );
}
