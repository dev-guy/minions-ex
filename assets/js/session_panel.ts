import { useSyncExternalStore } from "react";
import { navigate, parseSessionPath, sessionPath } from "./routes";

// Open session panels fill the content area, so the sidebar shows them as the
// "Session" view and other sections close them.
const panels = new Map<symbol, () => void>();
const listeners = new Set<() => void>();
const notify = () => listeners.forEach((listener) => listener());

export function registerSessionPanel(close: () => void) {
  const id = Symbol("session-panel");
  panels.set(id, close);
  notify();
  return () => {
    panels.delete(id);
    notify();
    // With the last panel closed, the path returns to the page beneath it.
    if (panels.size === 0 && parseSessionPath(window.location.pathname))
      navigate(returnPath ?? "/sessions", { replace: true });
  };
}

export function closeSessionPanels() {
  Array.from(panels.values()).forEach((close) => close());
}

export function useSessionPanelOpen() {
  return useSyncExternalStore(
    (listener) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    () => panels.size > 0,
  );
}

// The session an open panel is showing, as "kind:sessionId", so opening that
// session again can leave the panel alone instead of redrawing it.
let shown: string | null = null;
// The page the first open session was shown over, where closing returns.
let returnPath: string | null = null;

export function showingSession(key: string | null) {
  shown = key;
  // The path names the session shown. Opening one over a page adds a history
  // entry; switching between sessions replaces it.
  const [kind, sessionId] = key?.split(/:(.*)/) ?? [];
  if ((kind === "agent" || kind === "shell") && sessionId) {
    const onSession = !!parseSessionPath(window.location.pathname);
    if (!onSession) returnPath = window.location.pathname;
    navigate(sessionPath({ kind, sessionId }), { replace: onSession });
  }
  return () => {
    if (shown === key) shown = null;
  };
}

export const shownSession = () => shown;

// The page beneath an open session, which the app keeps showing while the
// path names the session.
export const sessionReturnPath = () => returnPath;
