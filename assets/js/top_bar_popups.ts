import { useEffect, useRef } from "react";

// The top bar's popups (agent inbox, reminders, account menu) show one at a
// time: opening one tells the others to close, and so does a click anywhere
// outside the open one.
const OPENED = "minions:top-bar-popup-opened";

export type TopBarPopup = "agent-inbox" | "reminders" | "account";

export function announceTopBarPopup(name: TopBarPopup) {
  window.dispatchEvent(new CustomEvent(OPENED, { detail: name }));
}

// Calls `onOpen` whenever any top bar popup opens.
export function useTopBarPopupOpened(onOpen: () => void) {
  const onOpenRef = useRef(onOpen);
  onOpenRef.current = onOpen;
  useEffect(() => {
    const listener = () => onOpenRef.current();
    window.addEventListener(OPENED, listener);
    return () => window.removeEventListener(OPENED, listener);
  }, []);
}

// Announces when `name` opens, and calls `close` when another popup opens or a
// pointer goes down outside every element matching `inside` (the popup and the
// button that toggles it).
export function useTopBarPopup(
  name: TopBarPopup,
  open: boolean,
  close: () => void,
  inside: string,
) {
  const closeRef = useRef(close);
  closeRef.current = close;
  useEffect(() => {
    if (!open) return;
    announceTopBarPopup(name);
    const closeIfOther = (event: Event) => {
      if ((event as CustomEvent<TopBarPopup>).detail !== name)
        closeRef.current();
    };
    // The path is taken at dispatch, so a click that removes its own target
    // (dismissing a row) still counts as inside.
    const closeIfOutside = (event: PointerEvent) => {
      const within = event
        .composedPath()
        .some((node) => node instanceof Element && node.matches(inside));
      if (!within) closeRef.current();
    };
    window.addEventListener(OPENED, closeIfOther);
    document.addEventListener("pointerdown", closeIfOutside, true);
    return () => {
      window.removeEventListener(OPENED, closeIfOther);
      document.removeEventListener("pointerdown", closeIfOutside, true);
    };
  }, [name, open, inside]);
}
