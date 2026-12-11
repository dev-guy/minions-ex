import type { Terminal } from "@xterm/xterm";

// Unmodified Esc or Enter leaves scrollback for live output.
export function returnsToLive(event: {
  key: string;
  ctrlKey: boolean;
  altKey: boolean;
  metaKey: boolean;
  shiftKey: boolean;
}): boolean {
  return (
    (event.key === "Escape" || event.key === "Enter") &&
    !event.ctrlKey &&
    !event.altKey &&
    !event.metaKey &&
    !event.shiftKey
  );
}

// Cmd-C on Mac, Ctrl-Shift-C elsewhere.
export function isCopyShortcut(event: KeyboardEvent): boolean {
  return (
    event.key.toLowerCase() === "c" &&
    ((event.metaKey && !event.ctrlKey && !event.altKey) ||
      (event.ctrlKey && event.shiftKey && !event.altKey))
  );
}

// A paste with an image and no text. Terminal agents such as Claude Code paste
// images on Ctrl-V by reading the system clipboard themselves.
export function pastesImageOnly(
  data: Pick<DataTransfer, "getData" | "items"> | null,
): boolean {
  if (!data || data.getData("text/plain")) return false;
  return Array.from(data.items).some(
    (item) => item.kind === "file" && item.type.startsWith("image/"),
  );
}

export function handleTerminalKey(
  event: KeyboardEvent,
  terminal: Pick<Terminal, "input" | "hasSelection" | "getSelection">,
  copyText: (text: string) => Promise<void>,
  applicationEscape = false,
): boolean {
  if (
    event.key === "Enter" &&
    event.shiftKey &&
    !event.ctrlKey &&
    !event.altKey &&
    !event.metaKey &&
    !event.isComposing
  ) {
    event.preventDefault();
    if (event.type === "keydown") terminal.input("\x1b[13;2u");
    return false;
  }

  // When tmux attached with the appesc feature, Esc gets mintty's unambiguous
  // sequence instead of a bare ESC that tmux would delay or merge into Meta.
  if (
    applicationEscape &&
    event.key === "Escape" &&
    !event.shiftKey &&
    !event.ctrlKey &&
    !event.altKey &&
    !event.metaKey &&
    !event.isComposing
  ) {
    event.preventDefault();
    if (event.type === "keydown") terminal.input("\x1bO[");
    return false;
  }

  if (isCopyShortcut(event) && terminal.hasSelection()) {
    if (event.type === "keydown") {
      event.preventDefault();
      void copyText(terminal.getSelection());
    }
    return false;
  }
  return true;
}
