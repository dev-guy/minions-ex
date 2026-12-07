import { useSyncExternalStore } from "react";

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

export function showingSession(key: string | null) {
  shown = key;
  return () => {
    if (shown === key) shown = null;
  };
}

export const shownSession = () => shown;
