import React, { useEffect, useRef, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import {
  workspaceSessionsKey,
  type WorkspaceSessions,
} from "./workspace_sessions";
import {
  sessionKey,
  type WorkspaceSession,
} from "./workspace_session_switcher";
import { NewSessionMenu, type SessionType } from "./new_session_menu";
import { StopSessionDialog } from "./stop_session_dialog";

// Matches Minions.Agents.SessionColor. Each color keeps white text readable.
export const sessionColors = [
  { value: "#0f766e", label: "Teal" },
  { value: "#7c3aed", label: "Violet" },
  { value: "#2e7d32", label: "Green" },
  { value: "#c2410c", label: "Orange" },
  { value: "#1d4ed8", label: "Blue" },
  { value: "#be185d", label: "Pink" },
  { value: "#a16207", label: "Gold" },
  { value: "#0369a1", label: "Sky" },
  { value: "#c62828", label: "Red" },
  { value: "#a21caf", label: "Magenta" },
];
const fallbackColor = "#374151";

type SessionChange = { name: string } | { color: string };
type SessionSnapshot = {
  session_id: string;
  name: string | null;
  color: string | null;
};

export function useUpdateSession() {
  const cache = useQueryClient();
  return async (session: WorkspaceSession, change: SessionChange) => {
    const updated = (await unwrap(
      rpc.agentAction({
        headers: headers(),
        input: {
          operation: "update_session",
          params: {
            session_id: session.sessionId,
            kind: session.kind,
            ...change,
          },
        },
      }),
    )) as SessionSnapshot;
    await cache.cancelQueries({ queryKey: workspaceSessionsKey });
    cache.setQueryData<WorkspaceSessions>(
      workspaceSessionsKey,
      (data) =>
        data && {
          ...data,
          runs: data.runs.map((run) =>
            run.session_id === updated.session_id
              ? { ...run, name: updated.name, color: updated.color }
              : run,
          ),
          terminals: data.terminals.map((terminal) =>
            terminal.session_id === updated.session_id
              ? {
                  ...terminal,
                  name: updated.name || terminal.name,
                  color: updated.color,
                }
              : terminal,
          ),
        },
    );
    void cache.invalidateQueries({ queryKey: workspaceSessionsKey });
  };
}

// Stops a session; its tab disappears once the session is marked closed.
export function useCloseSession() {
  const cache = useQueryClient();
  return async (session: Pick<WorkspaceSession, "kind" | "sessionId">) => {
    await unwrap(
      rpc.agentAction({
        headers: headers(),
        input: {
          operation: session.kind === "agent" ? "stop" : "stop_terminal",
          params: { session_id: session.sessionId },
        },
      }),
    );
    await cache.cancelQueries({ queryKey: workspaceSessionsKey });
    cache.setQueryData<WorkspaceSessions>(
      workspaceSessionsKey,
      (data) =>
        data && {
          ...data,
          runs: data.runs.map((run) =>
            run.session_id === session.sessionId
              ? { ...run, closed: true }
              : run,
          ),
          terminals: data.terminals.map((terminal) =>
            terminal.session_id === session.sessionId
              ? { ...terminal, closed: true }
              : terminal,
          ),
        },
    );
    void cache.invalidateQueries({ queryKey: workspaceSessionsKey });
    void cache.invalidateQueries({ queryKey: ["dashboard"] });
  };
}

// Tab order is a per-browser preference, kept per directory.
const orderStorageKey = (directoryId: string) =>
  `minions.session-tab-order.${directoryId}`;
function readOrder(directoryId: string): string[] {
  try {
    const order: unknown = JSON.parse(
      localStorage.getItem(orderStorageKey(directoryId)) || "[]",
    );
    return Array.isArray(order)
      ? order.filter((key): key is string => typeof key === "string")
      : [];
  } catch {
    return [];
  }
}
function writeOrder(directoryId: string, order: string[]) {
  try {
    localStorage.setItem(orderStorageKey(directoryId), JSON.stringify(order));
  } catch {
    // Ordering still works for this view without storage.
  }
}

function TabIcon({ name }: { name: "rename" | "random" | "color" | "stop" }) {
  return (
    <svg
      width="14"
      height="14"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.9"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {name === "rename" && (
        <path d="m16 3 5 5M4 15 16 3a3.54 3.54 0 0 1 5 5L9 20l-6 1 1-6Z" />
      )}
      {name === "random" && (
        <>
          <rect x="3" y="3" width="18" height="18" rx="3" />
          <path d="M8 8h.01M16 8h.01M12 12h.01M8 16h.01M16 16h.01" />
        </>
      )}
      {/* The power icon the other stop-session buttons use. */}
      {name === "stop" && <path d="M12 3v9M18.36 6.64a9 9 0 1 1-12.73 0" />}
      {name === "color" && (
        <>
          <path d="M12 3a9 9 0 0 0 0 18c1.1 0 1.8-.9 1.8-1.9 0-.5-.2-.9-.5-1.3-.3-.3-.5-.8-.5-1.3 0-1 .8-1.8 1.8-1.8H17a4 4 0 0 0 4-4c0-4.3-4-7.7-9-7.7Z" />
          <path d="M7.5 11.5h.01M10 7.5h.01M15 7.5h.01" />
        </>
      )}
    </svg>
  );
}

export function SessionTabs({
  directoryId,
  sessions,
  selected,
  onSelect,
  newSession,
  disabled = false,
}: {
  directoryId: string;
  sessions: WorkspaceSession[];
  selected: string | null;
  onSelect: (session: WorkspaceSession) => void;
  newSession?: {
    types: SessionType[];
    onSelect: (type: SessionType["id"]) => void;
  };
  disabled?: boolean;
}) {
  const update = useUpdateSession();
  const closeSession = useCloseSession();
  const [order, setOrder] = useState(() => readOrder(directoryId));
  const [dragging, setDragging] = useState<string | null>(null);
  const position = (session: WorkspaceSession) => {
    const index = order.indexOf(sessionKey(session));
    return index < 0 ? Number.MAX_SAFE_INTEGER : index;
  };
  // New sessions have no saved position, so they keep arriving at the end.
  const tabs = [...sessions].sort((a, b) => position(a) - position(b));
  function move(key: string, to: number) {
    const keys = tabs.map(sessionKey).filter((tab) => tab !== key);
    keys.splice(Math.max(0, Math.min(to, keys.length)), 0, key);
    setOrder(keys);
    writeOrder(directoryId, keys);
  }
  const strip = useRef<HTMLDivElement>(null);
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState("");
  const [menu, setMenu] = useState<"closed" | "colors">("closed");
  // The strip scrolls, so the color chooser sits outside it, aligned to the tab.
  const [menuLeft, setMenuLeft] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const active = sessions.find((session) => sessionKey(session) === selected);
  const activeKey = active && sessionKey(active);

  useEffect(() => {
    setEditing(false);
    setMenu("closed");
    setError("");
    strip.current
      ?.querySelector<HTMLElement>('[role="tab"][aria-selected="true"]')
      ?.scrollIntoView({ block: "nearest", inline: "nearest" });
  }, [activeKey]);

  useEffect(() => {
    if (menu === "closed") return;
    const close = (event: MouseEvent) => {
      if (
        !(event.target as Element).closest(
          ".session-tab-popover, .session-tab-color-button",
        )
      )
        setMenu("closed");
    };
    document.addEventListener("mousedown", close);
    return () => document.removeEventListener("mousedown", close);
  }, [menu]);

  async function change(change: SessionChange) {
    if (!active || busy) return;
    setBusy(true);
    setError("");
    try {
      await update(active, change);
      return true;
    } catch (error) {
      setError((error as Error).message);
      return false;
    } finally {
      setBusy(false);
    }
  }
  async function suggestName() {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      const { name } = (await unwrap(
        rpc.agentAction({
          headers: headers(),
          input: {
            operation: "random_session_name",
            params: { current: draft.trim() || active?.name },
          },
        }),
      )) as { name: string };
      setDraft(name);
      requestAnimationFrame(() =>
        document
          .getElementById(`session-tab-name-${active?.sessionId}`)
          ?.focus(),
      );
    } catch (error) {
      setError((error as Error).message);
    } finally {
      setBusy(false);
    }
  }
  const [stopping, setStopping] = useState<WorkspaceSession | null>(null);
  async function close(session: WorkspaceSession) {
    if (busy) return;
    const index = tabs.indexOf(session);
    const next = tabs[index + 1] || tabs[index - 1];
    setBusy(true);
    setError("");
    try {
      await closeSession(session);
      if (sessionKey(session) === activeKey) {
        if (next) onSelect(next);
      }
    } catch (error) {
      setError((error as Error).message);
    } finally {
      setBusy(false);
    }
  }
  const focusActiveTab = () =>
    requestAnimationFrame(() =>
      document.getElementById(`session-tab-${active?.sessionId}`)?.focus(),
    );
  async function saveName(event: React.FormEvent) {
    event.preventDefault();
    const name = draft.trim();
    if (!name) return;
    if (name === active?.name || (await change({ name }))) {
      setEditing(false);
      focusActiveTab();
    }
  }

  if (sessions.length === 0 && !newSession) return null;
  return (
    <div className="session-tabs">
      <div className="session-tab-row">
        {newSession && (
          <NewSessionMenu
            id={directoryId}
            variant="tab"
            types={newSession.types}
            onSelect={newSession.onSelect}
          />
        )}
        <div
          ref={strip}
          className="session-tab-strip"
          role="tablist"
          aria-label="Sessions"
        >
          {tabs.map((session, index) => {
            const key = sessionKey(session);
            const current = key === activeKey;
            return (
              <div
                key={key}
                className="session-tab"
                data-selected={current}
                data-dragging={dragging === key || undefined}
                draggable={!(current && editing) && !disabled}
                onDragStart={(event) => {
                  event.dataTransfer.effectAllowed = "move";
                  event.dataTransfer.setData("text/plain", session.name);
                  setDragging(key);
                }}
                onDragEnd={() => setDragging(null)}
                onDragOver={(event) => {
                  if (!dragging) return;
                  event.preventDefault();
                  if (dragging !== key) move(dragging, index);
                }}
                onDrop={(event) => {
                  event.preventDefault();
                  setDragging(null);
                }}
                style={
                  {
                    "--session-color": session.color || fallbackColor,
                  } as React.CSSProperties
                }
              >
                {current && editing ? (
                  <form
                    className="session-tab-rename"
                    onSubmit={saveName}
                    onBlur={(event) => {
                      if (
                        !busy &&
                        !event.currentTarget.contains(event.relatedTarget)
                      )
                        setEditing(false);
                    }}
                  >
                    <input
                      id={`session-tab-name-${session.sessionId}`}
                      aria-label="Session name"
                      value={draft}
                      maxLength={80}
                      required
                      autoFocus
                      disabled={busy}
                      onFocus={(event) => event.target.select()}
                      onChange={(event) => setDraft(event.target.value)}
                      onKeyDown={(event) => {
                        if (event.key !== "Escape") return;
                        event.preventDefault();
                        event.stopPropagation();
                        setEditing(false);
                        setError("");
                        focusActiveTab();
                      }}
                    />
                    <span className="session-tab-actions">
                      <button
                        id={`random-session-name-${session.sessionId}`}
                        type="button"
                        aria-label="Random session name"
                        title="Choose a random name for this tab"
                        aria-busy={busy}
                        disabled={disabled || busy}
                        // Safari doesn't focus clicked buttons; keep focus in the input.
                        onMouseDown={(event) => event.preventDefault()}
                        onClick={() => void suggestName()}
                      >
                        <TabIcon name="random" />
                      </button>
                    </span>
                  </form>
                ) : (
                  <button
                    id={`session-tab-${session.sessionId}`}
                    type="button"
                    role="tab"
                    className="session-tab-label"
                    aria-selected={current}
                    tabIndex={current ? 0 : -1}
                    title={`${session.name} · ${session.status}`}
                    disabled={disabled}
                    onClick={() => onSelect(session)}
                    aria-keyshortcuts="Alt+ArrowLeft Alt+ArrowRight"
                    onKeyDown={(event) => {
                      if (
                        !["ArrowLeft", "ArrowRight", "Home", "End"].includes(
                          event.key,
                        )
                      )
                        return;
                      event.preventDefault();
                      if (event.altKey) {
                        // Alt+Arrow moves the tab itself.
                        if (event.key === "Home" || event.key === "End") return;
                        move(
                          key,
                          index + (event.key === "ArrowRight" ? 1 : -1),
                        );
                        requestAnimationFrame(() =>
                          document
                            .getElementById(`session-tab-${session.sessionId}`)
                            ?.focus(),
                        );
                        return;
                      }
                      const next =
                        event.key === "Home"
                          ? 0
                          : event.key === "End"
                            ? tabs.length - 1
                            : (index +
                                (event.key === "ArrowRight" ? 1 : -1) +
                                tabs.length) %
                              tabs.length;
                      onSelect(tabs[next]);
                      requestAnimationFrame(() =>
                        document
                          .getElementById(`session-tab-${tabs[next].sessionId}`)
                          ?.focus(),
                      );
                    }}
                  >
                    {current && (
                      <span className="session-tab-marker" aria-hidden="true" />
                    )}
                    <span className="session-tab-name">{session.name}</span>
                  </button>
                )}
                {current && !editing && (
                  <span className="session-tab-actions">
                    <button
                      id={`rename-session-${session.sessionId}`}
                      type="button"
                      aria-label="Rename session"
                      title="Rename session"
                      disabled={disabled || busy}
                      onClick={() => {
                        setDraft(session.name);
                        setMenu("closed");
                        setEditing(true);
                      }}
                    >
                      <TabIcon name="rename" />
                    </button>
                    <button
                      id={`change-tab-color-${session.sessionId}`}
                      type="button"
                      className="session-tab-color-button"
                      aria-label="Change tab color"
                      title="Change tab color"
                      aria-haspopup="dialog"
                      aria-expanded={menu !== "closed"}
                      disabled={disabled || busy}
                      onClick={(event) => {
                        const tab =
                          event.currentTarget.closest<HTMLElement>(
                            ".session-tab",
                          );
                        setMenuLeft(
                          (tab?.offsetLeft ?? 0) -
                            (strip.current?.scrollLeft ?? 0),
                        );
                        setMenu(menu === "closed" ? "colors" : "closed");
                      }}
                    >
                      <TabIcon name="color" />
                    </button>
                  </span>
                )}
                {!(current && editing) && (
                  <button
                    id={`close-session-${session.sessionId}`}
                    type="button"
                    className="session-tab-close"
                    aria-label={`Close ${session.name}`}
                    title="Close tab and stop this session"
                    tabIndex={current ? 0 : -1}
                    disabled={disabled || busy}
                    onClick={() => setStopping(session)}
                  >
                    <TabIcon name="stop" />
                  </button>
                )}
              </div>
            );
          })}
        </div>
      </div>
      {active && menu !== "closed" && (
        <div
          className="session-tab-popover"
          role="dialog"
          aria-label="Change tab color"
          style={{ left: menuLeft + (strip.current?.offsetLeft ?? 0) }}
          onKeyDown={(event) => {
            if (event.key !== "Escape") return;
            event.preventDefault();
            event.stopPropagation();
            setMenu("closed");
            document
              .getElementById(`change-tab-color-${active.sessionId}`)
              ?.focus();
          }}
        >
          <fieldset className="session-color-picker">
            <legend>Tab color</legend>
            <div className="session-color-swatches">
              {sessionColors.map((color, index) => (
                <button
                  key={color.value}
                  id={`tab-color-${color.value.slice(1)}`}
                  type="button"
                  aria-label={color.label}
                  title={color.label}
                  aria-pressed={active.color === color.value}
                  autoFocus={
                    active.color ? active.color === color.value : index === 0
                  }
                  disabled={busy}
                  style={{ background: color.value }}
                  onClick={async () => {
                    if (
                      color.value === active.color ||
                      (await change({ color: color.value }))
                    ) {
                      setMenu("closed");
                      focusActiveTab();
                    }
                  }}
                />
              ))}
            </div>
          </fieldset>
        </div>
      )}
      {stopping && (
        <StopSessionDialog
          id="stop-session-tab-dialog"
          title="Stop this session?"
          description={`“${stopping.name}” and its running processes will be stopped.`}
          onConfirm={() => close(stopping)}
          onClose={() => setStopping(null)}
        />
      )}
      {error && (
        <p className="session-tabs-error" role="alert">
          {error}
        </p>
      )}
    </div>
  );
}
