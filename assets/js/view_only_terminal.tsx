import React, { useEffect, useRef, type RefObject } from "react";
import type { Channel } from "phoenix";
import { Terminal } from "@xterm/xterm";
import { FitAddon } from "@xterm/addon-fit";
import { Unicode11Addon } from "@xterm/addon-unicode11";
import { handleTerminalKey } from "./terminal_keyboard";
import {
  terminalFontFamily,
  type TerminalPreferences,
} from "./terminal_settings";

// This renderer never sends input or resize events to the shared tmux pane.
export function ViewOnlyTerminal({
  id,
  channel,
  preferences,
  scrollback,
  terminalRef,
  refreshRef,
  onSelection,
  onScrolled,
  onCopy,
  onError,
}: {
  id: string;
  channel: Channel;
  preferences: TerminalPreferences;
  scrollback: number;
  terminalRef: RefObject<Terminal | null>;
  refreshRef: RefObject<((force?: boolean) => void) | null>;
  onSelection: (selected: boolean) => void;
  onScrolled: (scrolled: boolean) => void;
  onCopy: (text: string) => Promise<void>;
  onError: (message: string) => void;
}) {
  const container = useRef<HTMLDivElement>(null);
  const fitRef = useRef<FitAddon | null>(null);
  const copyRef = useRef(onCopy);
  copyRef.current = onCopy;
  useEffect(() => {
    let disposed = false;
    let pending = false;
    let forceRefresh = false;
    let previous = "";
    let timer: ReturnType<typeof setTimeout> | undefined;
    const terminal = new Terminal({
      // Needed for terminal.unicode below.
      allowProposedApi: true,
      disableStdin: true,
      convertEol: true,
      cursorBlink: false,
      scrollbar: { showScrollbar: true, width: 14 },
      theme: {
        background: "#111827",
        foreground: "#e5e7eb",
        scrollbarSliderBackground: "#64748b80",
        scrollbarSliderHoverBackground: "#94a3b8b3",
        scrollbarSliderActiveBackground: "#cbd5e1cc",
      },
    });
    terminalRef.current = terminal;
    terminal.open(container.current!);
    const fit = new FitAddon();
    terminal.loadAddon(fit);
    fitRef.current = fit;
    // tmux counts emoji such as ❌ as two columns; xterm's default Unicode 6
    // widths count one, so later cells land a column off and leave residue.
    terminal.loadAddon(new Unicode11Addon());
    terminal.unicode.activeVersion = "11";
    const resize = new ResizeObserver(() => fit.fit());
    resize.observe(container.current!);
    const selection = terminal.onSelectionChange(() =>
      onSelection(terminal.hasSelection()),
    );
    terminal.attachCustomKeyEventHandler((event) =>
      handleTerminalKey(event, terminal, (text) => copyRef.current(text)),
    );
    const following = () =>
      !terminal.hasSelection() &&
      terminal.buffer.active.viewportY === terminal.buffer.active.baseY;
    const refresh = (force = false) => {
      forceRefresh ||= force;
      if (force) {
        terminal.clearSelection();
        terminal.scrollToBottom();
      }
      if (pending || (!forceRefresh && !following())) return;
      pending = true;
      const jump = forceRefresh;
      forceRefresh = false;
      channel
        .push("history", { ansi: true })
        .receive("ok", (reply: { output: string }) => {
          pending = false;
          if (disposed) return;
          // A reader may have scrolled or selected text while the request ran.
          if ((jump || following()) && reply.output !== previous) {
            const append =
              previous.length > 0 && reply.output.startsWith(previous);
            // An inline agent redraws its live area, so most snapshots rewrite the
            // whole history. RIS then synchronized output paints that as one frame
            // instead of a blank terminal followed by the refill.
            terminal.write(
              append
                ? reply.output.slice(previous.length)
                : `\x1bc\x1b[?2026h${reply.output}\x1b[?2026l`,
              () => {
                if (!disposed) terminal.scrollToBottom();
              },
            );
            previous = reply.output;
          }
          if (forceRefresh) refresh(true);
        })
        .receive("error", (reply: { message: string }) => {
          pending = false;
          if (!disposed) onError(reply.message);
        })
        .receive("timeout", () => {
          pending = false;
        });
    };
    refreshRef.current = (force = false) => {
      if (force) refresh(true);
      else if (!timer)
        timer = setTimeout(() => {
          timer = undefined;
          refresh();
        }, 500);
    };
    const atBottom = () =>
      terminal.buffer.active.viewportY >= terminal.buffer.active.baseY;
    const scroll = terminal.onScroll(() => {
      onScrolled(!atBottom());
      if (following()) refreshRef.current?.();
    });
    // Also follow native viewport scrolling from the wheel and scrollbar.
    const viewport = container.current!.querySelector(".xterm-viewport");
    const userScroll = () => onScrolled(!atBottom());
    viewport?.addEventListener("scroll", userScroll, { passive: true });
    refresh(true);
    return () => {
      disposed = true;
      if (timer) clearTimeout(timer);
      refreshRef.current = null;
      terminalRef.current = null;
      fitRef.current = null;
      resize.disconnect();
      selection.dispose();
      scroll.dispose();
      viewport?.removeEventListener("scroll", userScroll);
      onScrolled(false);
      terminal.dispose();
    };
  }, [channel, terminalRef, refreshRef, onSelection, onScrolled, onError]);
  useEffect(() => {
    const terminal = terminalRef.current;
    if (!terminal) return;
    terminal.options.fontFamily = terminalFontFamily(preferences.font_family);
    terminal.options.fontSize = preferences.font_size;
    terminal.options.scrollback = scrollback;
    fitRef.current?.fit();
  }, [preferences.font_family, preferences.font_size, scrollback, terminalRef]);
  return (
    <div
      ref={container}
      className="agent-terminal"
      id={id}
      aria-label="Independent terminal history"
    />
  );
}
