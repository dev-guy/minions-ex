import { TerminalFullscreenButton } from "./terminal_fullscreen_button";
import { recordTerminalVisit, type TerminalVisit } from "./terminal_history";
import { workspaceSessionsKey } from "./workspace_sessions";
import React, { useEffect, useRef, useState } from "react";
import { Socket, type Channel } from "phoenix";
import { Terminal } from "@xterm/xterm";
import { FitAddon } from "@xterm/addon-fit";
import { Unicode11Addon } from "@xterm/addon-unicode11";
import { WebLinksAddon } from "@xterm/addon-web-links";
import {
  handleTerminalKey,
  isCopyShortcut,
  pastesImageOnly,
  returnsToLive,
} from "./terminal_keyboard";
import { attachTerminalDragSelection } from "./terminal_mouse";
import { chunkTerminalInput } from "./terminal_input";
import { ViewOnlyTerminal } from "./view_only_terminal";
import { useQueryClient } from "@tanstack/react-query";
import { rpc, headers, unwrap } from "./api";
import { jumpButtonPositions } from "./jump_button";
import {
  defaultTerminalPreferences,
  terminalFontFamily,
  type TerminalPreferences,
  useTerminalSettings,
} from "./terminal_settings";
import { defaultHistoryLimit, useTmuxSettings } from "./tmux_settings";

function openTerminalLink(event: MouseEvent, uri: string) {
  if (event.metaKey || event.ctrlKey) {
    window.open(uri, "_blank", "noopener,noreferrer");
  }
}

function TerminalToolbarIcon({
  name,
  busy = false,
}: {
  name:
    | "bottom"
    | "copy"
    | "check"
    | "select"
    | "text"
    | "control"
    | "clear"
    | "refresh";
  busy?: boolean;
}) {
  const paths = {
    bottom: "M12 5v14m-6-6 6 6 6-6",
    copy: "M10 8h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2ZM4 16a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2",
    check: "M20 6 9 17l-5-5",
    select: "M8 3h8M12 3v18M8 21h8M4 8v8m16-8v8",
    text: "M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-6-6Zm0 0v6h6M8 13h8m-8 4h8",
    control:
      "M4 5h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2Zm2 4h.01M10 9h.01M14 9h.01M18 9h.01M6 13h.01M10 13h.01M14 13h.01M18 13h.01M8 16h8",
    clear: "M3 6h18M3 12h9M3 18h6m6-5 6 6m0-6-6 6",
    refresh: "M20 7v5h-5M4 17v-5h5M6 6a8 8 0 0 1 14 6M4 12a8 8 0 0 0 14 6",
  };
  return (
    <svg
      width="18"
      height="18"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={busy ? "animate-spin" : undefined}
    >
      <path d={paths[busy ? "refresh" : name]} />
    </svg>
  );
}

export function EmbeddedTerminal({
  sessionId,
  shell = false,
  fontPreferences,
  onClosed,
  historyContext,
  fullScreen = false,
  onToggleFullScreen,
  sessionTabs,
  label,
}: {
  sessionTabs?: React.ReactNode;
  // The terminal's accessible name, such as "Claude terminal".
  label?: string;
  fullScreen?: boolean;
  onToggleFullScreen?: () => void;
  historyContext?: Omit<TerminalVisit, "sessionId" | "kind" | "visitedAt">;
  sessionId: string;
  shell?: boolean;
  fontPreferences?: TerminalPreferences;
  onClosed?: () => void;
}) {
  const historyContextRef = useRef(historyContext);
  historyContextRef.current = historyContext;
  useEffect(() => {
    if (historyContextRef.current)
      recordTerminalVisit({
        ...historyContextRef.current,
        sessionId,
        kind: shell ? "shell" : "agent",
      });
  }, [sessionId, shell]);
  const cache = useQueryClient();
  const onClosedRef = useRef(onClosed);
  onClosedRef.current = onClosed;
  const container = useRef<HTMLDivElement>(null);
  const channelRef = useRef<Channel | null>(null);
  // Set from each join: whether this session's tmux client attached with appesc.
  const applicationEscapeRef = useRef(false);
  const terminalRef = useRef<Terminal | null>(null);
  const viewOnlyTerminalRef = useRef<Terminal | null>(null);
  const refreshHistoryRef = useRef<((force?: boolean) => void) | null>(null);
  const historySelectionRef = useRef("");
  // tmux reports a mouse selection a round trip after the click, so a quick
  // Cmd-C waits for it instead of finding nothing selected.
  const pendingSelectionRef = useRef<{
    until: number;
    waiters: (() => void)[];
  }>({ until: 0, waiters: [] });
  const settlePendingSelection = () => {
    const pending = pendingSelectionRef.current;
    pending.until = 0;
    pending.waiters.splice(0).forEach((wake) => wake());
  };
  const awaitPendingSelection = () => {
    const pending = pendingSelectionRef.current;
    const remaining = pending.until - Date.now();
    if (remaining <= 0) return Promise.resolve();
    return new Promise<void>((resolve) => {
      const timer = window.setTimeout(settlePendingSelection, remaining);
      pending.waiters.push(() => {
        window.clearTimeout(timer);
        resolve();
      });
    });
  };
  const appScreenRef = useRef(false);
  const resizeRef = useRef<(() => void) | null>(null);
  const savedPreferences =
    useTerminalSettings().data || defaultTerminalPreferences;
  const preferences = fontPreferences || savedPreferences;
  const scrollback =
    useTmuxSettings().data?.history_limit ?? defaultHistoryLimit;
  const textRef = useRef<HTMLTextAreaElement>(null);
  const [hasSelection, setHasSelection] = useState(false);
  const [selectMode, setSelectMode] = useState(false);
  const textSelectionActive = selectMode || hasSelection;
  const [showText, setShowText] = useState(false);
  const [outputText, setOutputText] = useState("");
  const [copyStatus, setCopyStatus] = useState("");
  const [copied, setCopied] = useState(false);
  const copiedTimer = useRef<number | undefined>(undefined);
  const [clearingHistory, setClearingHistory] = useState(false);
  // True while the reader views history above the live screen.
  const [scrolled, setScrolled] = useState(false);
  const scrolledRef = useRef(false);
  scrolledRef.current = scrolled;
  const scrollCheckRef = useRef<ReturnType<typeof setTimeout> | undefined>(
    undefined,
  );
  // tmux owns the controller's history, so ask it after scroll gestures.
  const checkScroll = () => {
    if (scrollCheckRef.current) clearTimeout(scrollCheckRef.current);
    scrollCheckRef.current = setTimeout(() => {
      scrollCheckRef.current = undefined;
      if (viewOnlyTerminalRef.current) return;
      channelRef.current
        ?.push("scroll_state", {})
        .receive("ok", (reply: { scrolled: boolean }) => {
          if (!viewOnlyTerminalRef.current) setScrolled(reply.scrolled);
        });
    }, 150);
  };
  const checkScrollRef = useRef(checkScroll);
  checkScrollRef.current = checkScroll;
  const loadHistory = () => {
    setOutputText(snapshot());
    setShowText(true);
    setCopyStatus("");
    channelRef.current
      ?.push("history", {})
      .receive("ok", (reply: { output: string }) => setOutputText(reply.output))
      .receive("error", (reply: { message: string }) =>
        setCopyStatus(reply.message),
      );
  };
  const exitTextSelection = (returnToLive = false) => {
    if (mine && (returnToLive || historySelectionRef.current))
      channelRef.current?.push("clear_selection", {
        return_to_live: returnToLive,
      });
    historySelectionRef.current = "";
    setHasSelection(false);
    setSelectMode(false);
    if (returnToLive) setShowText(false);
    const field = textRef.current;
    if (field && !returnToLive) {
      const scrollTop = field.scrollTop;
      const scrollLeft = field.scrollLeft;
      field.setSelectionRange(field.selectionEnd, field.selectionEnd);
      field.focus({ preventScroll: true });
      field.scrollTop = scrollTop;
      field.scrollLeft = scrollLeft;
    }
    terminalRef.current?.clearSelection();
    viewOnlyTerminalRef.current?.clearSelection();
    if (!showText || returnToLive)
      (viewOnlyTerminalRef.current || terminalRef.current)?.focus();
  };

  const snapshot = () => {
    const buffer = (viewOnlyTerminalRef.current || terminalRef.current)?.buffer
      .active;
    if (!buffer) return "";
    let text = "";
    for (let row = 0; row < buffer.length; row++) {
      const line = buffer.getLine(row);
      if (line)
        text +=
          (row > 0 && !line.isWrapped ? "\n" : "") +
          line.translateToString(true);
    }
    return text.trimEnd();
  };
  const copyText = async (text: string) => {
    if (!text) {
      setCopyStatus("No output to copy yet.");
      return;
    }
    // Leave tmux history before the clipboard write settles, so a paste right
    // after copying reaches the program instead of tmux copy mode.
    if (!showText) jumpToBottomRef.current();
    try {
      await navigator.clipboard.writeText(text);
      if (showText) exitTextSelection();
      setCopyStatus("Copied");
      setCopied(true);
      window.clearTimeout(copiedTimer.current);
      copiedTimer.current = window.setTimeout(() => setCopied(false), 1500);
    } catch {
      setCopyStatus("Open Text view to select and copy with your browser.");
    }
  };
  const copyTextRef = useRef(copyText);
  copyTextRef.current = copyText;
  const jumpToBottom = () => {
    exitTextSelection(true);
    (viewOnlyTerminalRef.current || terminalRef.current)?.scrollToBottom();
    refreshHistoryRef.current?.(true);
    setScrolled(false);
  };
  const jumpToBottomAndFocus = () => {
    jumpToBottom();
    (viewOnlyTerminalRef.current || terminalRef.current)?.focus();
  };
  const jumpToBottomRef = useRef(jumpToBottom);
  jumpToBottomRef.current = jumpToBottom;
  const copyOutput = () => {
    const field = textRef.current;
    const selected =
      field && field.selectionEnd > field.selectionStart
        ? field.value.slice(field.selectionStart, field.selectionEnd)
        : "";
    void copyText(
      selected ||
        viewOnlyTerminalRef.current?.getSelection() ||
        historySelectionRef.current ||
        terminalRef.current?.getSelection() ||
        (showText ? outputText : snapshot()),
    );
  };
  const [connection, setConnection] = useState("Connecting…");
  const [mine, setMine] = useState(false);
  const [error, setError] = useState("");
  const [ended, setEnded] = useState(false);
  useEffect(() => {
    setConnection("Connecting…");
    setMine(false);
    setEnded(false);
    setError("");
    setHasSelection(false);
    setScrolled(false);
    historySelectionRef.current = "";
    let disposed = false;
    let socket: Socket | undefined;
    let preparing = false;
    let controller = false;
    let retry: ReturnType<typeof setTimeout> | undefined;
    const terminal = new Terminal({
      // Needed for terminal.unicode below.
      allowProposedApi: true,
      cursorBlink: true,
      disableStdin: true,
      fontFamily: terminalFontFamily(defaultTerminalPreferences.font_family),
      fontSize: defaultTerminalPreferences.font_size,
      scrollback: defaultHistoryLimit,
      // tmux owns the history and renders its draggable scrollbar.
      scrollbar: { showScrollbar: false },
      macOptionClickForcesSelection: true,
      rightClickSelectsWord: true,
      linkHandler: { activate: openTerminalLink },
      theme: {
        background: "#111827",
        foreground: "#e5e7eb",
        scrollbarSliderBackground: "#64748b80",
        scrollbarSliderHoverBackground: "#94a3b8b3",
        scrollbarSliderActiveBackground: "#cbd5e1cc",
      },
    });
    terminalRef.current = terminal;
    const clipboardSelection = terminal.parser.registerOscHandler(
      52,
      (data) => {
        if (!controller) return true;
        const separator = data.indexOf(";");
        if (separator < 0) return true;
        try {
          const bytes = Uint8Array.from(
            atob(data.slice(separator + 1)),
            (char) => char.charCodeAt(0),
          );
          historySelectionRef.current = new TextDecoder().decode(bytes);
          setHasSelection(Boolean(historySelectionRef.current));
          setCopyStatus("");
          settlePendingSelection();
        } catch {
          // Ignore unsupported clipboard queries or malformed selection data.
        }
        return true;
      },
    );
    const bufferChange = terminal.buffer.onBufferChange(() => {
      resizeRef.current?.();
    });
    const selection = terminal.onSelectionChange(() => {
      if (viewOnlyTerminalRef.current) return;
      setHasSelection(
        terminal.hasSelection() || Boolean(historySelectionRef.current),
      );
      setCopyStatus("");
    });
    terminal.attachCustomKeyEventHandler((event) => {
      // tmux history consumes keys, so Esc and Enter cannot reach the program
      // while scrolled up. Otherwise they stay with the program, e.g. agent
      // interrupt or prompt submission.
      if (scrolledRef.current && !event.isComposing && returnsToLive(event)) {
        if (event.type === "keydown") {
          event.preventDefault();
          jumpToBottomRef.current();
        }
        return false;
      }
      if (event.type === "keydown") checkScrollRef.current();
      if (
        isCopyShortcut(event) &&
        pendingSelectionRef.current.until > Date.now() &&
        !terminal.hasSelection() &&
        !historySelectionRef.current
      ) {
        if (event.type === "keydown") {
          event.preventDefault();
          void awaitPendingSelection().then(() => {
            const text = terminal.getSelection() || historySelectionRef.current;
            if (text) void copyTextRef.current(text);
          });
        }
        return false;
      }
      return handleTerminalKey(
        event,
        {
          input: (data) => terminal.input(data),
          hasSelection: () =>
            terminal.hasSelection() || Boolean(historySelectionRef.current),
          getSelection: () =>
            terminal.getSelection() || historySelectionRef.current,
        },
        (text) => copyTextRef.current(text),
        applicationEscapeRef.current,
      );
    });
    const fit = new FitAddon();
    terminal.loadAddon(fit);
    terminal.loadAddon(new WebLinksAddon(openTerminalLink));
    // tmux counts emoji such as ❌ as two columns; xterm's default Unicode 6
    // widths count one, so later cells land a column off and leave residue.
    terminal.loadAddon(new Unicode11Addon());
    terminal.unicode.activeVersion = "11";
    terminal.open(container.current!);
    const detachDragSelection = attachTerminalDragSelection(
      terminal,
      () => {
        if (historySelectionRef.current)
          channelRef.current?.push("clear_selection", {});
        historySelectionRef.current = "";
        setHasSelection(false);
        // Resolves before the drag threshold in practice; until then tmux selects.
        appScreenRef.current = false;
        channelRef.current
          ?.push("scroll_state", {})
          .receive("ok", (reply: { scrolled: boolean; alternate: boolean }) => {
            appScreenRef.current = reply.alternate && !reply.scrolled;
          });
      },
      () => appScreenRef.current,
      () => terminal.getSelection() || historySelectionRef.current,
      () => {
        pendingSelectionRef.current.until = Date.now() + 1000;
      },
    );
    const resize = () => {
      const dimensions = fit.proposeDimensions();
      // A hidden panel (e.g. while Settings is open) measures as NaN.
      if (!dimensions || isNaN(dimensions.cols) || isNaN(dimensions.rows))
        return;
      if (terminal.buffer.active.type === "alternate") {
        const screen = terminal.element?.querySelector(".xterm-screen");
        const width = screen?.getBoundingClientRect().width;
        const cellWidth = width ? width / terminal.cols : 0;
        if (cellWidth && terminal.element) {
          terminal.resize(
            Math.max(2, Math.floor(terminal.element.clientWidth / cellWidth)),
            dimensions.rows,
          );
        } else {
          terminal.resize(dimensions.cols, dimensions.rows);
        }
      } else {
        terminal.resize(dimensions.cols, dimensions.rows);
      }
      channelRef.current?.push("resize", {
        cols: terminal.cols,
        rows: terminal.rows,
      });
    };
    const element = container.current!;
    // Capture: xterm stops wheel and mouse events it reports to tmux.
    const scrollGesture = () => checkScrollRef.current();
    element.addEventListener("wheel", scrollGesture, {
      capture: true,
      passive: true,
    });
    element.addEventListener("mouseup", scrollGesture, true);
    // Capture, so xterm's own paste handler never sends an empty paste.
    const imagePaste = (event: ClipboardEvent) => {
      if (!pastesImageOnly(event.clipboardData)) return;
      event.preventDefault();
      event.stopPropagation();
      terminal.input("\x16");
    };
    element.addEventListener("paste", imagePaste, true);
    const observer = new ResizeObserver(resize);
    resizeRef.current = resize;
    observer.observe(container.current!);
    const input = terminal.onData((data) => {
      for (const chunk of chunkTerminalInput(data))
        channelRef.current
          ?.push("input", { data: chunk })
          .receive("ok", () => setError(""))
          .receive("error", (reply) => setError(reply.message));
    });
    const write = (encoded: string) =>
      terminal.write(
        Uint8Array.from(atob(encoded), (char) => char.charCodeAt(0)),
      );
    const reconnect = () => {
      if (disposed || retry) return;
      controller = false;
      terminal.options.disableStdin = true;
      setMine(false);
      setConnection("Reconnecting…");
      retry = setTimeout(() => {
        retry = undefined;
        void connect();
      }, 2500);
    };
    async function connect() {
      if (disposed) return;
      const previousSocket = socket;
      socket = undefined;
      previousSocket?.disconnect();
      try {
        const attachment = (await unwrap(
          rpc.agentAction({
            headers: headers(),
            input: {
              operation: shell ? "attach_terminal" : "attach",
              params: { session_id: sessionId },
            },
          }),
        )) as { token: string };
        if (disposed) return;
        socket = new Socket("/agent-socket", {
          params: { token: attachment.token },
          reconnectAfterMs: () => 60_000,
        });
        const transport = socket;
        const reconnectTransport = () => {
          if (socket === transport) reconnect();
        };
        socket.onError(reconnectTransport);
        socket.onClose(reconnectTransport);
        const channel = socket.channel(`agent:${sessionId}`, {});
        channelRef.current = channel;
        channel.on("output", (payload) => {
          write(payload.data);
          refreshHistoryRef.current?.();
        });
        channel.on("history_cleared", () => {
          terminal.clear();
          terminal.clearSelection();
          historySelectionRef.current = "";
          setHasSelection(false);
          setSelectMode(false);
          setShowText(false);
          setOutputText("");
          setCopyStatus("Scrollback cleared");
          refreshHistoryRef.current?.(true);
        });
        channel.on("automation", (payload) => {
          preparing = payload.active && !payload.inputAllowed;
          terminal.options.disableStdin = preparing || !controller;
          setConnection(preparing ? "Preparing action…" : "Connected");
          setError("");
        });
        channel.on("control", (payload) => {
          controller = payload.mine;
          historySelectionRef.current = "";
          setHasSelection(false);
          setMine(payload.mine);
          setError("");
          terminal.options.disableStdin = preparing || !payload.mine;
        });
        channel.on("ended", (payload) => {
          setEnded(true);
          setMine(false);
          terminal.options.disableStdin = true;
          setConnection("Terminal ended");
          if (payload.closed) {
            void cache.invalidateQueries({ queryKey: workspaceSessionsKey });
            onClosedRef.current?.();
          }
        });
        channel.onError(reconnectTransport);
        socket.connect();
        channel
          .join()
          .receive("ok", (payload) => {
            terminal.reset();
            // Replay is bounded and may omit tmux's initial screen/mouse setup.
            // Establish its alternate screen before replaying existing content.
            terminal.write("\x1b[?1049h");
            write(payload.output);
            terminal.write("\x1b[?1000h\x1b[?1002h\x1b[?1006h");
            setEnded(payload.ended);
            applicationEscapeRef.current = payload.applicationEscape === true;
            preparing = payload.automating && !payload.inputAllowed;
            setConnection(
              payload.ended
                ? "Terminal ended"
                : preparing
                  ? "Preparing action…"
                  : "Connected",
            );
            setError("");
            resize();
            if (!payload.ended && !payload.controlled) {
              channel
                .push("control", {})
                // A session left scrolled up in tmux history opens at the live
                // screen. Only the controller may leave tmux history.
                .receive("ok", () =>
                  channel
                    .push("scroll_state", {})
                    .receive("ok", (reply: { scrolled: boolean }) => {
                      if (!reply.scrolled) return;
                      channel.push("clear_selection", { return_to_live: true });
                      setScrolled(false);
                    }),
                )
                .receive("error", (reply) => setError(reply.message));
            }
          })
          .receive("error", (payload) => {
            setError(payload.message);
            reconnect();
          });
      } catch (e) {
        if (!disposed) {
          setError((e as Error).message);
          reconnect();
        }
      }
    }
    void connect();
    return () => {
      disposed = true;
      if (retry) clearTimeout(retry);
      if (scrollCheckRef.current) clearTimeout(scrollCheckRef.current);
      element.removeEventListener("wheel", scrollGesture, true);
      element.removeEventListener("mouseup", scrollGesture, true);
      element.removeEventListener("paste", imagePaste, true);
      observer.disconnect();
      detachDragSelection();
      input.dispose();
      selection.dispose();
      clipboardSelection.dispose();
      bufferChange.dispose();
      terminalRef.current = null;
      resizeRef.current = null;
      channelRef.current = null;
      socket?.disconnect();
      terminal.dispose();
    };
  }, [sessionId, shell, cache]);
  useEffect(() => {
    // The live and view-only renderers keep separate scroll positions.
    setScrolled(false);
    if (mine) checkScrollRef.current();
  }, [mine]);
  useEffect(() => {
    // Control reveals the live terminal. Focus after React commits that change.
    if (mine && terminalRef.current?.element?.getClientRects().length) {
      resizeRef.current?.();
      terminalRef.current.focus();
    }
  }, [mine]);
  useEffect(() => {
    const terminal = terminalRef.current;
    if (!terminal) return;
    terminal.options.mouseEventsRequireAlt = selectMode;
    if (!selectMode) terminal.clearSelection();
  }, [selectMode, sessionId, shell, cache]);
  useEffect(() => {
    const terminal = terminalRef.current;
    if (terminal) terminal.options.scrollback = scrollback;
  }, [sessionId, shell, scrollback]);
  useEffect(() => {
    const terminal = terminalRef.current;
    if (!terminal) return;
    let cancelled = false;
    terminal.options.fontFamily = terminalFontFamily(preferences.font_family);
    terminal.options.fontSize = preferences.font_size;
    resizeRef.current?.();
    if (preferences.font_family === "MesloLGS NF") {
      void Promise.all(
        ["normal", "bold", "italic", "bold italic"].map((style) =>
          document.fonts.load(
            `${style} ${preferences.font_size}px "MesloLGS NF"`,
          ),
        ),
      )
        .then(() => {
          if (cancelled) return;
          terminal.clearTextureAtlas();
          resizeRef.current?.();
          terminal.refresh(0, terminal.rows - 1);
        })
        .catch(() => {
          // Keep the monospace fallback if a font download fails.
        });
    }
    return () => {
      cancelled = true;
    };
  }, [sessionId, preferences.font_family, preferences.font_size]);
  return (
    <>
      {sessionTabs}
      <section
        className="agent-terminal-section"
        aria-label={label ?? (shell ? "Workspace terminal" : "Agent terminal")}
        onKeyDownCapture={(event) => {
          if (event.key !== "Escape" || !textSelectionActive) return;
          event.preventDefault();
          event.stopPropagation();
          exitTextSelection();
        }}
        onKeyDown={(event) => {
          // Open menus and the rename input stop Esc before it reaches here.
          // The controlling terminal handles Esc and Enter in its key handler.
          // Enter on a focused control, such as a toolbar button, keeps its action.
          if (
            !scrolled ||
            !returnsToLive(event) ||
            (event.key === "Enter" &&
              (event.target as HTMLElement).closest(
                "button, a, input, select, textarea:not(.xterm-helper-textarea)",
              )) ||
            terminalRef.current?.element?.contains(event.target as Node)
          )
            return;
          event.preventDefault();
          event.stopPropagation();
          jumpToBottom();
        }}
        onCopyCapture={(event) => {
          if (showText) return;
          const selected =
            viewOnlyTerminalRef.current?.getSelection() ||
            historySelectionRef.current ||
            terminalRef.current?.getSelection();
          if (!selected) return;
          event.preventDefault();
          event.stopPropagation();
          void copyText(selected);
        }}
      >
        <div className="agent-terminal-toolbar">
          <div className="agent-terminal-tools">
            <button
              className="secondary terminal-icon-button"
              title={
                mine
                  ? "Release control and return to view-only"
                  : "Take control of this terminal"
              }
              aria-label={mine ? "Release control" : "Take control"}
              aria-pressed={mine}
              disabled={ended || (!mine && connection !== "Connected")}
              onClick={() =>
                channelRef.current
                  ?.push(
                    mine ? "release_control" : "control",
                    mine ? {} : { takeover: true },
                  )
                  .receive("error", (payload) => setError(payload.message))
              }
            >
              <TerminalToolbarIcon name="control" />
            </button>
            {onToggleFullScreen && (
              <TerminalFullscreenButton
                active={fullScreen}
                onClick={onToggleFullScreen}
              />
            )}
            <button
              type="button"
              className="secondary terminal-icon-button"
              title={
                hasSelection
                  ? "Copy selection"
                  : "Copy output (selected text, or all output if nothing is selected)"
              }
              aria-label={hasSelection ? "Copy selection" : "Copy output"}
              data-copied={copied}
              onClick={copyOutput}
            >
              <TerminalToolbarIcon name={copied ? "check" : "copy"} />
            </button>
            <button
              id={`select-mode-${sessionId}`}
              type="button"
              className="secondary terminal-icon-button terminal-select-mode"
              aria-label={
                textSelectionActive ? "Exit text selection" : "Select text"
              }
              aria-pressed={textSelectionActive}
              aria-controls={`terminal-${sessionId}`}
              title={
                textSelectionActive
                  ? "Exit text selection without changing the scroll position"
                  : "Select text from terminal history"
              }
              onClick={() => {
                if (textSelectionActive) exitTextSelection();
                else {
                  setSelectMode(true);
                  loadHistory();
                }
              }}
            >
              <TerminalToolbarIcon name="select" />
            </button>
            <button
              type="button"
              className="secondary terminal-icon-button"
              title={
                showText
                  ? "Hide text view"
                  : "Text view: show output for browser selection and copying"
              }
              aria-label={showText ? "Hide text view" : "Text view"}
              aria-expanded={showText}
              aria-controls={`terminal-text-${sessionId}`}
              onClick={() => {
                if (showText) exitTextSelection(true);
                else loadHistory();
                setCopyStatus("");
              }}
            >
              <TerminalToolbarIcon name="text" />
            </button>
            <button
              id={`clear-history-${sessionId}`}
              type="button"
              className="secondary terminal-icon-button"
              disabled={
                !mine || ended || connection !== "Connected" || clearingHistory
              }
              aria-label={
                clearingHistory ? "Clearing scrollback" : "Clear scrollback"
              }
              title="Clear scrollback buffer"
              aria-busy={clearingHistory}
              onClick={() => {
                setClearingHistory(true);
                channelRef.current
                  ?.push("clear_history", {})
                  .receive("ok", () => {
                    setClearingHistory(false);
                    setError("");
                  })
                  .receive("error", (reply: { message: string }) => {
                    setClearingHistory(false);
                    setError(reply.message);
                  })
                  .receive("timeout", () => {
                    setClearingHistory(false);
                    setError("Clearing scrollback timed out. Try again.");
                  });
              }}
            >
              <TerminalToolbarIcon name="clear" busy={clearingHistory} />
            </button>
          </div>
          <div className="agent-terminal-status">
            {copyStatus && <span role="status">{copyStatus}</span>}
            <span role="status">
              {connection} · {mine ? "You control the terminal" : "View only"}
            </span>
          </div>
        </div>
        {error && (
          <p className="agent-error" role="alert">
            {error}
          </p>
        )}
        <div className="agent-terminal-viewport" hidden={showText}>
          <div
            ref={container}
            className="agent-terminal"
            id={`terminal-${sessionId}`}
            hidden={showText || (!mine && connection === "Connected")}
          />
          {!mine &&
            connection === "Connected" &&
            !showText &&
            channelRef.current && (
              <ViewOnlyTerminal
                id={`view-only-terminal-${sessionId}`}
                channel={channelRef.current}
                preferences={preferences}
                scrollback={scrollback}
                terminalRef={viewOnlyTerminalRef}
                refreshRef={refreshHistoryRef}
                onSelection={setHasSelection}
                onScrolled={setScrolled}
                onCopy={copyText}
                onError={setError}
              />
            )}
          {scrolled &&
            !ended &&
            connection === "Connected" &&
            jumpButtonPositions.map((position) =>
              position === "center" ? (
                <button
                  key={position}
                  id={`jump-to-bottom-${sessionId}`}
                  type="button"
                  className="jump-button terminal-jump-button"
                  aria-label="Jump to bottom"
                  aria-keyshortcuts="Escape Enter"
                  aria-describedby={`jump-to-bottom-hint-${sessionId}`}
                  onClick={jumpToBottomAndFocus}
                >
                  <TerminalToolbarIcon name="bottom" />
                  <span
                    id={`jump-to-bottom-hint-${sessionId}`}
                    className="jump-button-hint"
                    role="tooltip"
                  >
                    Jump to bottom (Esc or Enter)
                  </span>
                </button>
              ) : (
                <button
                  key={position}
                  type="button"
                  className={`jump-button terminal-jump-button jump-button-${position}`}
                  tabIndex={-1}
                  aria-hidden="true"
                  onClick={jumpToBottomAndFocus}
                >
                  <TerminalToolbarIcon name="bottom" />
                </button>
              ),
            )}
        </div>
        {showText && (
          <div
            className="agent-terminal-text-view"
            id={`terminal-text-${sessionId}`}
          >
            <div className="agent-terminal-toolbar">
              <span>
                History snapshot · drag past an edge to scroll and select
              </span>
              <button
                type="button"
                className="secondary terminal-icon-button"
                aria-label="Refresh text"
                title="Refresh text"
                onClick={() => {
                  loadHistory();
                }}
              >
                <TerminalToolbarIcon name="refresh" />
              </button>
            </div>
            <textarea
              ref={textRef}
              aria-label="Terminal output text"
              readOnly
              autoFocus
              spellCheck={false}
              value={outputText}
              onCopy={(event) => {
                const field = event.currentTarget;
                if (field.selectionStart === field.selectionEnd) return;
                event.preventDefault();
                void copyText(
                  field.value.slice(field.selectionStart, field.selectionEnd),
                );
              }}
              onClick={(event) => {
                const field = event.currentTarget;
                if (
                  selectMode &&
                  event.detail === 1 &&
                  field.selectionStart === field.selectionEnd
                ) {
                  exitTextSelection();
                }
              }}
              style={{
                fontFamily: terminalFontFamily(preferences.font_family),
                fontSize: preferences.font_size,
              }}
            />
          </div>
        )}
      </section>
    </>
  );
}
