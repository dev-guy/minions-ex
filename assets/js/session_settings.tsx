import React, { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import { setIdleTimeoutMinutes } from "./idle_logout";

export type SessionLimits = {
  default_idle_minutes: number;
  max_idle_minutes: number;
};

export const sessionSettingsKey = ["session-settings"];

export function useSessionSettings() {
  return useQuery({
    queryKey: sessionSettingsKey,
    queryFn: async () =>
      (await unwrap(
        rpc.sessionSettings({ headers: headers() }),
      )) as SessionLimits,
    staleTime: Infinity,
  });
}

export const formatMinutes = (minutes: number) =>
  minutes % 60 === 0
    ? `${minutes / 60} hour${minutes === 60 ? "" : "s"}`
    : `${minutes} minute${minutes === 1 ? "" : "s"}`;

// Idle timeout choices: the system default, then lengths up to the maximum. A saved
// choice is always listed so the dialog shows it.
export function idleTimeoutOptions(
  defaultMinutes: number,
  maxMinutes: number,
  current: number | null,
) {
  const minutes = [
    ...new Set([
      ...[15, 30, 60, 120, 240, 480, 1440].filter((m) => m <= maxMinutes),
      maxMinutes,
      ...(current ? [current] : []),
    ]),
  ].sort((a, b) => a - b);
  return [
    {
      value: "default",
      label: `Use default (${formatMinutes(defaultMinutes)})`,
    },
    ...minutes.map((value) => ({
      value: String(value),
      label: formatMinutes(value),
    })),
  ];
}

export const idleTimeoutWarning = (value: string, defaultMinutes: number) =>
  value !== "default" && Number(value) > defaultMinutes
    ? `Longer than the ${formatMinutes(defaultMinutes)} default. An unattended browser stays signed in, with access to this machine's terminals, for that long.`
    : null;

// The signed-in user's own idle timeout, within the installation's limits.
function OwnIdleTimeout({
  choice,
  limits,
  onSaved,
}: {
  choice: number | null;
  limits: SessionLimits;
  onSaved?: () => void;
}) {
  const fromAccount = choice == null ? "default" : String(choice);
  const [saved, setSaved] = useState(fromAccount);
  const [value, setValue] = useState(fromAccount);
  // Follow a choice saved elsewhere, such as the profile dialog.
  const [seen, setSeen] = useState(fromAccount);
  if (seen !== fromAccount) {
    setSeen(fromAccount);
    setSaved(fromAccount);
    setValue(fromAccount);
  }
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  return (
    <form
      id="own-idle-timeout-form"
      className="agent-form"
      onSubmit={async (event) => {
        event.preventDefault();
        setSaving(true);
        setError("");
        setNotice("");
        try {
          const result = await unwrap(
            rpc.updateIdleTimeout({
              headers: headers(),
              input: {
                idleTimeoutMinutes: value === "default" ? null : Number(value),
              },
            }),
          );
          setIdleTimeoutMinutes(result.idle_effective_minutes as number);
          setSaved(value);
          onSaved?.();
          setNotice("Your idle timeout was saved");
        } catch (error) {
          setError(
            error instanceof Error
              ? error.message
              : "Could not save your idle timeout",
          );
        } finally {
          setSaving(false);
        }
      }}
    >
      <label htmlFor="own-idle-timeout">
        Sign me out after inactivity
        <select
          id="own-idle-timeout"
          value={value}
          disabled={saving}
          aria-describedby="own-idle-timeout-warning"
          onChange={(event) => {
            setValue(event.target.value);
            setError("");
            setNotice("");
          }}
        >
          {idleTimeoutOptions(
            limits.default_idle_minutes,
            limits.max_idle_minutes,
            choice,
          ).map((option) => (
            <option key={option.value} value={option.value}>
              {option.label}
            </option>
          ))}
        </select>
        <small>Applies only to you and follows you to other browsers.</small>
        {/* Always rendered so screen readers announce the warning when it appears. */}
        <span
          id="own-idle-timeout-warning"
          className="field-warning"
          role="status"
        >
          {idleTimeoutWarning(value, limits.default_idle_minutes)}
        </span>
      </label>
      <button
        id="save-own-idle-timeout"
        aria-busy={saving}
        disabled={saving || value === saved}
      >
        {saving ? "Saving…" : "Save my idle timeout"}
      </button>
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {notice && <p role="status">{notice}</p>}
    </form>
  );
}

// Idle sign-out: the user's own timeout, then the installation-wide limits, which
// only administrators can change.
export function SessionSettings({
  admin,
  choice,
  onSaved,
}: {
  admin: boolean;
  choice: number | null;
  onSaved?: () => void;
}) {
  const settings = useSessionSettings();
  const cache = useQueryClient();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const locked = saving || !admin;

  return (
    <section
      className="panel terminal-settings"
      aria-labelledby="session-settings-title"
    >
      <h2 id="session-settings-title">Sign-in</h2>
      <p className="muted">
        How long a browser can sit idle before the application signs it out. A
        signed-in browser can type into this machine's terminals, so shorter is
        safer.
      </p>
      {settings.isPending ? (
        <p role="status">Loading sign-in settings…</p>
      ) : settings.isError ? (
        <div role="alert">
          <p>Could not load sign-in settings.</p>
          <button type="button" onClick={() => void settings.refetch()}>
            Retry
          </button>
        </div>
      ) : (
        <>
          <OwnIdleTimeout
            choice={choice}
            limits={settings.data}
            onSaved={onSaved}
          />
          <h3>Limits for everyone</h3>
          <p className="muted" role="note">
            {admin
              ? "The default applies to users who haven't chosen their own timeout; nobody can choose longer than the maximum."
              : "Only administrators can change these limits."}
          </p>
          <form
            id="session-settings-form"
            className="agent-form"
            key={JSON.stringify(settings.data)}
            onChange={() => {
              setError("");
              setNotice("");
            }}
            onSubmit={async (event) => {
              event.preventDefault();
              const values = new FormData(event.currentTarget);
              setSaving(true);
              setError("");
              setNotice("");
              try {
                const saved = await unwrap(
                  rpc.updateSessionSettings({
                    headers: headers(),
                    input: {
                      defaultIdleMinutes: Number(
                        values.get("default_idle_minutes"),
                      ),
                      maxIdleMinutes: Number(values.get("max_idle_minutes")),
                    },
                  }),
                );
                cache.setQueryData(sessionSettingsKey, saved);
                onSaved?.();
                setNotice("Sign-in settings saved");
              } catch (error) {
                setError(
                  error instanceof Error
                    ? error.message
                    : "Could not save sign-in settings",
                );
              } finally {
                setSaving(false);
              }
            }}
          >
            <label htmlFor="session-default-idle">
              Default idle timeout (minutes)
              <input
                id="session-default-idle"
                name="default_idle_minutes"
                type="number"
                required
                min={5}
                max={1440}
                step={1}
                defaultValue={settings.data.default_idle_minutes}
                disabled={locked}
              />
              <small>
                Default: 30. Applies to users who haven't chosen their own.
              </small>
            </label>
            <label htmlFor="session-max-idle">
              Maximum idle timeout (minutes)
              <input
                id="session-max-idle"
                name="max_idle_minutes"
                type="number"
                required
                min={5}
                max={1440}
                step={1}
                defaultValue={settings.data.max_idle_minutes}
                disabled={locked}
              />
              <small>
                Default: 120. The longest limit any user can choose. Lowering it
                also shortens existing longer choices.
              </small>
            </label>
            {admin && (
              <button
                id="save-session-settings"
                aria-busy={saving}
                disabled={saving}
              >
                {saving ? "Saving…" : "Save sign-in settings"}
              </button>
            )}
          </form>
        </>
      )}
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      {notice && <p role="status">{notice}</p>}
    </section>
  );
}
