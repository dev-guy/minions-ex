import React, { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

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

// Installation-wide idle sign-out limits. Only administrators can change them.
export function SessionSettings({
  admin,
  onSaved,
}: {
  admin: boolean;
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
        How long a browser can sit idle before the application signs it out. A signed-in
        browser can type into this machine's terminals, so shorter is safer.
        Each user can choose their own limit in their profile, up to the
        maximum.
      </p>
      {!admin && (
        <p className="muted" role="note">
          Only administrators can change these limits.
        </p>
      )}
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
