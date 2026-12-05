import React, { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

export type TerminalPreferences = {
  font_family: string;
  font_size: number;
};
export const defaultTerminalPreferences: TerminalPreferences = {
  font_family: "MesloLGS NF",
  font_size: 13,
};
export const terminalFontFamily = (family: string) =>
  family === "system"
    ? '"SFMono-Regular", Menlo, monospace'
    : `"${family}", monospace`;

export function useTerminalSettings() {
  return useQuery({
    queryKey: ["terminal-settings"],
    queryFn: async () => {
      const session = await unwrap(rpc.userSession({ headers: headers() }));
      return session.terminal_settings as TerminalPreferences;
    },
    staleTime: Infinity,
  });
}

export function TerminalSettings({
  compact = false,
  onPreview,
  onSaved,
  idPrefix = "terminal",
}: {
  compact?: boolean;
  onPreview?: (preferences: TerminalPreferences | null) => void;
  onSaved?: () => void;
  idPrefix?: string;
}) {
  const settings = useTerminalSettings();
  const cache = useQueryClient();
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState("");
  return (
    <section
      className={compact ? "terminal-appearance" : "panel terminal-settings"}
      aria-label="Terminal settings"
    >
      {compact ? (
        <header className="terminal-settings-heading">
          <h3>Terminal preferences</h3>
          <p>Customize the appearance of all your terminals.</p>
        </header>
      ) : (
        <h2>Terminal settings</h2>
      )}
      {settings.isPending ? (
        <p role="status">Loading terminal settings…</p>
      ) : settings.isError ? (
        <div role="alert">
          <p>Could not load terminal settings.</p>
          <button
            type="button"
            title="Retry loading terminal settings"
            onClick={() => void settings.refetch()}
          >
            Retry
          </button>
        </div>
      ) : (
        <form
          id={`${idPrefix}-settings-form`}
          className={compact ? "terminal-appearance-form" : "agent-form"}
          key={`${settings.data.font_family}-${settings.data.font_size}`}
          onReset={() => {
            onPreview?.(null);
            setNotice("Saved terminal settings restored");
          }}
          onChange={(event) => {
            const values = new FormData(event.currentTarget);
            if (event.currentTarget.checkValidity()) {
              onPreview?.({
                font_family: String(values.get("fontFamily")),
                font_size: Number(values.get("fontSize")),
              });
            }
            setNotice("");
          }}
          onSubmit={async (event) => {
            event.preventDefault();
            const values = new FormData(event.currentTarget);
            setSaving(true);
            setNotice("");
            try {
              const saved = await unwrap(
                rpc.updateTerminalSettings({
                  headers: headers(),
                  input: {
                    terminalFontFamily: String(values.get("fontFamily")),
                    terminalFontSize: Number(values.get("fontSize")),
                  },
                }),
              );
              cache.setQueryData(["terminal-settings"], saved);
              onSaved?.();
              setNotice("Terminal settings saved");
            } catch (error) {
              setNotice(
                error instanceof Error
                  ? error.message
                  : "Could not save settings",
              );
            } finally {
              setSaving(false);
            }
          }}
        >
          <label htmlFor={`${idPrefix}-font-family`}>
            Font family
            <select
              id={`${idPrefix}-font-family`}
              name="fontFamily"
              defaultValue={settings.data.font_family}
              disabled={saving}
            >
              {Array.from(
                new Set([
                  "MesloLGS NF",
                  "system",
                  "Menlo",
                  "Monaco",
                  "Consolas",
                  "Courier New",
                  "JetBrainsMono Nerd Font",
                  "FiraCode Nerd Font",
                  settings.data.font_family,
                ]),
              ).map((family) => (
                <option key={family} value={family}>
                  {family === "MesloLGS NF"
                    ? "MesloLGS NF (default)"
                    : family === "system"
                      ? "System monospace"
                      : family}
                </option>
              ))}
            </select>
          </label>
          <label htmlFor={`${idPrefix}-font-size`}>
            Font size (px)
            <input
              id={`${idPrefix}-font-size`}
              name="fontSize"
              type="number"
              min={10}
              max={32}
              step={1}
              required
              defaultValue={settings.data.font_size}
              disabled={saving}
            />
          </label>
          <div className="terminal-settings-actions">
            <button
              id={`${idPrefix}-save-settings`}
              title="Save terminal settings"
              type="submit"
              aria-busy={saving}
              disabled={saving}
            >
              {saving ? "Saving…" : "Save terminal settings"}
            </button>
            <button
              id={`${idPrefix}-revert-settings`}
              title="Revert to saved terminal settings"
              type="reset"
              className="secondary"
              aria-busy={saving}
              disabled={saving}
            >
              Revert
            </button>
          </div>
        </form>
      )}
      {notice && <p role="status">{notice}</p>}
    </section>
  );
}
