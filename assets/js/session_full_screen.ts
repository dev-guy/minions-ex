import { useEffect, useSyncExternalStore } from "react";

// Full screen belongs to the session panel rather than one panel instance:
// changing sessions mounts a new panel, and full screen carries over to it.
let active = false;
const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
};

export function setSessionFullScreen(value: boolean) {
  if (value === active) return;
  active = value;
  listeners.forEach((listener) => listener());
}

export const useSessionFullScreen = () =>
  useSyncExternalStore(subscribe, () => active);

// The browser can still leave full screen (held Esc, or no Keyboard Lock).
if (typeof document !== "undefined")
  document.addEventListener("fullscreenchange", () => {
    if (!document.fullscreenElement) setSessionFullScreen(false);
  });

type KeyboardLock = {
  lock?: (keys: string[]) => Promise<void>;
  unlock?: () => void;
};

// Panels showing full screen. The page, not a panel, is the browser's full
// screen element, so switching panels doesn't leave it; full screen ends once
// no panel shows it after the switch has rendered.
let shown = 0;

// Full screen also hides the browser's own chrome. If the browser refuses, the
// panel still fills the page.
export function useBrowserFullScreen(on: boolean) {
  useEffect(() => {
    if (!on) return;
    shown++;
    // Where supported (Chromium), Keyboard Lock sends Esc to the terminal
    // instead of leaving full screen; holding Esc still exits.
    const keyboard = (navigator as Navigator & { keyboard?: KeyboardLock })
      .keyboard;
    if (!document.fullscreenElement)
      document.documentElement
        .requestFullscreen?.()
        .then(() => keyboard?.lock?.(["Escape"]))
        .catch(() => {});
    return () => {
      shown--;
      window.setTimeout(() => {
        if (shown > 0) return;
        setSessionFullScreen(false);
        keyboard?.unlock?.();
        if (document.fullscreenElement)
          void document.exitFullscreen().catch(() => {});
      });
    };
  }, [on]);
}
