import React, { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

type TmuxPreferences = {
  application_escape: boolean;
  escape_time: number;
  history_limit: number;
  scrollbars: boolean;
};

export const defaultHistoryLimit = 20_000;

export function useTmuxSettings() {
  return useQuery({
    queryKey: ["tmux-settings"],
    queryFn: async () =>
      (await unwrap(
        rpc.tmuxSettings({ headers: headers() }),
      )) as TmuxPreferences,
    staleTime: Infinity,
  });
}

export function TmuxSettings() {
  const settings = useTmuxSettings();
  const cache = useQueryClient();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  return (
    <section
      className="panel terminal-settings"
      aria-labelledby="tmux-settings-title"
    >
      <h2 id="tmux-settings-title">tmux</h2>
      <p className="muted">
        Saved options apply to everyone using this application. Open terminals
        pick them up the next time they attach; the scrollback limit applies to
        sessions started after saving.
      </p>
      {settings.isPending ? (
        <p role="status">Loading tmux settings…</p>
      ) : settings.isError ? (
        <div role="alert">
          <p>Could not load tmux settings.</p>
          <button type="button" onClick={() => void settings.refetch()}>
            Retry
          </button>
        </div>
      ) : (
        <form
          id="tmux-settings-form"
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
                rpc.updateTmuxSettings({
                  headers: headers(),
                  input: {
                    applicationEscape:
                      values.get("application_escape") === "on",
                    escapeTime: Number(values.get("escape_time")),
                    historyLimit: Number(values.get("history_limit")),
                    scrollbars: values.get("scrollbars") === "on",
                  },
                }),
              );
              cache.setQueryData(["tmux-settings"], saved);
              setNotice("tmux settings saved");
            } catch (error) {
              setError(
                error instanceof Error
                  ? error.message
                  : "Could not save tmux settings",
              );
            } finally {
              setSaving(false);
            }
          }}
        >
          <label
            className="tmux-checkbox-setting"
            htmlFor="tmux-application-escape"
          >
            <input
              id="tmux-application-escape"
              name="application_escape"
              type="checkbox"
              defaultChecked={settings.data.application_escape}
              disabled={saving}
            />
            <span>
              Unambiguous Esc key
              <small>
                Default: on. Esc reaches programs immediately, and Esc followed
                quickly by a key is not read as Alt+key (e.g. ê in vim).
              </small>
            </span>
          </label>
          <label htmlFor="tmux-escape-time">
            Escape time (ms)
            <input
              id="tmux-escape-time"
              name="escape_time"
              type="number"
              required
              min={0}
              max={2000}
              step={1}
              defaultValue={settings.data.escape_time}
              disabled={saving}
            />
            <small>
              Default: 10. How long tmux waits after Esc to tell it from a key
              sequence, when the unambiguous Esc key is off.
            </small>
          </label>
          <label htmlFor="tmux-history-limit">
            Scrollback buffer (lines)
            <input
              id="tmux-history-limit"
              name="history_limit"
              type="number"
              required
              min={0}
              max={1_000_000}
              step={1}
              defaultValue={settings.data.history_limit}
              disabled={saving}
            />
            <small>
              Default: 20,000 lines. Set to 0 to disable scrollback.
            </small>
          </label>
          <label className="tmux-checkbox-setting" htmlFor="tmux-scrollbars">
            <input
              id="tmux-scrollbars"
              name="scrollbars"
              type="checkbox"
              defaultChecked={settings.data.scrollbars}
              disabled={saving}
            />
            <span>
              Scrollbars
              <small>Default: on. Shows a scrollbar beside each pane.</small>
            </span>
          </label>
          <button id="save-tmux-settings" aria-busy={saving} disabled={saving}>
            {saving ? "Saving…" : "Save tmux settings"}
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
