import React, { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

type RefreshPreferences = {
  git_active_seconds: number;
  git_idle_seconds: number;
  github_minutes: number;
  ticket_minutes: number;
  directory_scan_minutes: number;
  harness_usage_minutes: number;
};

export function useRefreshSettings() {
  return useQuery({
    queryKey: ["refresh-settings"],
    queryFn: async () =>
      (await unwrap(
        rpc.refreshSettings({ headers: headers() }),
      )) as RefreshPreferences,
    staleTime: 60_000,
    refetchInterval: 60_000,
    refetchIntervalInBackground: false,
    refetchOnWindowFocus: "always",
  });
}

export function RefreshSettings() {
  const settings = useRefreshSettings();
  const cache = useQueryClient();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  return (
    <section
      className="panel terminal-settings"
      aria-labelledby="refresh-settings-title"
    >
      <h2 id="refresh-settings-title">Refresh intervals</h2>
      <p className="muted">
        Saved intervals apply to everyone using this application. Git state
        refreshes while Workspace or Directories is visible; polling pauses when
        the browser tab is in the background. GitHub checks, tracked ticket
        refreshes, and full directory scans continue in the background and use
        the saved schedule within a minute. Tracked tickets refresh their title,
        description, status, assignee, and cycle until their Linear state is
        completed or canceled. Harness usage checks start each enabled harness
        briefly to read its usage command, such as <code>/usage</code>, and show
        the result in Settings → Harnesses.
      </p>
      {settings.isPending ? (
        <p role="status">Loading refresh settings…</p>
      ) : settings.isError ? (
        <div role="alert">
          <p>Could not load refresh settings.</p>
          <button type="button" onClick={() => void settings.refetch()}>
            Retry
          </button>
        </div>
      ) : (
        <form
          id="refresh-settings-form"
          className="agent-form refresh-settings-form"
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
                rpc.updateRefreshSettings({
                  headers: headers(),
                  input: {
                    gitActiveSeconds: Number(values.get("git_active_seconds")),
                    gitIdleSeconds: Number(values.get("git_idle_seconds")),
                    githubMinutes: Number(values.get("github_minutes")),
                    ticketMinutes: Number(values.get("ticket_minutes")),
                    directoryScanMinutes: Number(
                      values.get("directory_scan_minutes"),
                    ),
                    harnessUsageMinutes: Number(
                      values.get("harness_usage_minutes"),
                    ),
                  },
                }),
              );
              cache.setQueryData(["refresh-settings"], saved);
              setNotice("Refresh intervals saved");
            } catch (error) {
              setError(
                error instanceof Error
                  ? error.message
                  : "Could not save refresh settings",
              );
            } finally {
              setSaving(false);
            }
          }}
        >
          {(
            [
              [
                "git_active_seconds",
                "Git state during active sessions (seconds)",
                10,
                3600,
              ],
              ["git_idle_seconds", "Git state while idle (seconds)", 10, 3600],
              ["github_minutes", "GitHub checks (minutes)", 1, 1440],
              [
                "ticket_minutes",
                "Incomplete tracked tickets (minutes)",
                1,
                1440,
              ],
              [
                "directory_scan_minutes",
                "Full directory scans (minutes)",
                1,
                1440,
              ],
              ["harness_usage_minutes", "Harness usage (minutes)", 5, 1440],
            ] as const
          ).map(([name, label, min, max]) => (
            <label key={name} htmlFor={`refresh-${name}`}>
              {label}
              <input
                id={`refresh-${name}`}
                name={name}
                type="number"
                required
                min={min}
                max={max}
                step={1}
                defaultValue={settings.data[name]}
                disabled={saving}
              />
              <small>
                {min}–{max.toLocaleString()}
              </small>
            </label>
          ))}
          <button
            id="save-refresh-settings"
            aria-busy={saving}
            disabled={saving}
          >
            {saving ? "Saving…" : "Save refresh intervals"}
          </button>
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
