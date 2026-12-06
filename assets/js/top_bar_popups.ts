import { useEffect, useRef } from "react";

// The top bar's popups (agent inbox, reminders, account menu) show one at a
// time: opening one tells the others to close.
const OPENED = "minions:top-bar-popup-opened";

export type TopBarPopup = "agent-inbox" | "reminders" | "account";

export function announceTopBarPopup(name: TopBarPopup) {
  window.dispatchEvent(new CustomEvent(OPENED, { detail: name }));
}

// Announces when `name` opens, and calls `close` when another popup opens.
export function useTopBarPopup(
  name: TopBarPopup,
  open: boolean,
  close: () => void,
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
    window.addEventListener(OPENED, closeIfOther);
    return () => window.removeEventListener(OPENED, closeIfOther);
  }, [name, open]);
}
