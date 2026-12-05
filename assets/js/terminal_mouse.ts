import type { Terminal } from "@xterm/xterm";

// The 1-based terminal cell under a pointer coordinate, clamped to the grid.
function cell(position: number, start: number, size: number, count: number) {
  return Math.max(
    1,
    Math.min(count, Math.floor(((position - start) / size) * count) + 1),
  );
}

// Preserve application clicks while routing drags and multi-clicks to text selection.
export function attachTerminalDragSelection(
  terminal: Terminal,
  onHistorySelection = () => {},
  appScreenActive = () => false,
  selectedText = () => "",
  // tmux is selecting text that has not reached the browser yet.
  onSelectionPending = () => {},
): () => void {
  const element = terminal.element!;
  const document = element.ownerDocument;
  const window = document.defaultView!;
  const isMac = ["Macintosh", "MacIntel", "MacPPC", "Mac68K"].includes(
    window.navigator.platform,
  );
  let press: MouseEvent | undefined;
  let selecting = false;
  let historySelecting = false;
  let replaying = false;
  let contextPress = false;
  let extendPress = false;
  let edgePointer: MouseEvent | undefined;
  let edgeTimer: number | undefined;
  const stopEdgeScroll = () => {
    if (edgeTimer !== undefined) window.clearInterval(edgeTimer);
    edgeTimer = undefined;
    edgePointer = undefined;
  };
  const updateEdgeScroll = (event: MouseEvent) => {
    const bounds = element
      .querySelector(".xterm-screen")
      ?.getBoundingClientRect();
    if (
      !historySelecting ||
      !bounds ||
      (event.clientY >= bounds.top && event.clientY < bounds.bottom)
    ) {
      stopEdgeScroll();
      return;
    }
    edgePointer = event;
    if (edgeTimer !== undefined) return;
    // Horizontal edge motion can cancel tmux's repeat timer, while xterm
    // deduplicates subsequent reports at the same clamped coordinates.
    edgeTimer = window.setInterval(() => {
      const pointer = edgePointer;
      const screen = element.querySelector(".xterm-screen");
      if (
        !pointer ||
        !screen ||
        terminal.options.disableStdin ||
        terminal.options.mouseEventsRequireAlt ||
        terminal.buffer.active.type !== "alternate" ||
        terminal.modes.mouseTrackingMode === "none"
      ) {
        stopEdgeScroll();
        return;
      }
      const bounds = screen.getBoundingClientRect();
      const column = cell(
        pointer.clientX,
        bounds.left,
        bounds.width,
        terminal.cols,
      );
      const row = pointer.clientY < bounds.top ? 1 : terminal.rows;
      // Re-enter the edge from the adjacent row in one input batch: identical
      // reports alone do not restart tmux's drag timer after it has stopped.
      const insideRow = row === 1 ? 2 : terminal.rows - 1;
      terminal.input(
        `\x1b[<32;${column};${insideRow}M\x1b[<32;${column};${row}M`,
      );
    }, 100);
  };

  const replay = (
    event: MouseEvent,
    target: EventTarget,
    selection = false,
  ) => {
    replaying = true;
    try {
      target.dispatchEvent(
        new window.MouseEvent(event.type, {
          bubbles: true,
          cancelable: true,
          composed: true,
          view: window,
          detail: event.detail,
          clientX: event.clientX,
          clientY: event.clientY,
          screenX: event.screenX,
          screenY: event.screenY,
          button: event.button,
          buttons: event.type === "mousemove" ? 0 : event.buttons,
          shiftKey: event.shiftKey || (selection && !isMac),
          altKey: event.altKey || (selection && isMac),
          ctrlKey: event.ctrlKey,
          metaKey: event.metaKey,
        }),
      );
    } finally {
      replaying = false;
    }
  };
  const suppress = (event: MouseEvent) => {
    event.preventDefault();
    event.stopImmediatePropagation();
  };
  const cancel = () => {
    stopEdgeScroll();
    const lastPress = press;
    press = undefined;
    if (selecting) {
      replay(
        new window.MouseEvent("mouseup", {
          button: 0,
          buttons: 0,
          clientX: lastPress?.clientX,
          clientY: lastPress?.clientY,
        }),
        document,
      );
      selecting = false;
    }
    historySelecting = false;
  };
  const onHistoryScrollbar = (event: MouseEvent) => {
    const screen = element.querySelector(".xterm-screen");
    if (!screen || terminal.buffer.active.type !== "alternate") return false;
    const bounds = screen.getBoundingClientRect();
    // tmux renders its history scrollbar in the rightmost terminal column.
    return event.clientX >= bounds.right - bounds.width / terminal.cols;
  };
  // xterm keeps a shift-click for its own selection on Windows and Linux, so
  // report it to tmux directly, which extends its frozen history selection.
  const extendsHistorySelection = (event: MouseEvent) => {
    const screen = element.querySelector(".xterm-screen");
    return (
      event.button === 0 &&
      event.detail === 1 &&
      event.shiftKey &&
      !event.altKey &&
      !event.ctrlKey &&
      !event.metaKey &&
      !terminal.options.disableStdin &&
      !terminal.options.mouseEventsRequireAlt &&
      terminal.modes.mouseTrackingMode !== "none" &&
      terminal.buffer.active.type === "alternate" &&
      !appScreenActive() &&
      !onHistoryScrollbar(event) &&
      !!screen?.contains(event.target as Node)
    );
  };
  const onMouseDown = (event: MouseEvent) => {
    if (replaying) return;
    cancel();
    extendPress = extendsHistorySelection(event);
    if (extendPress) {
      suppress(event);
      const bounds = element
        .querySelector(".xterm-screen")!
        .getBoundingClientRect();
      const column = cell(
        event.clientX,
        bounds.left,
        bounds.width,
        terminal.cols,
      );
      const row = cell(event.clientY, bounds.top, bounds.height, terminal.rows);
      terminal.input(`\x1b[<4;${column};${row}M\x1b[<4;${column};${row}m`);
      return;
    }
    // With text selected, right-click opens the browser menu to copy it. tmux
    // must not see the press: it would drop its selection and open its own menu.
    // Alt+right-click still opens tmux's menu.
    contextPress =
      event.button === 2 &&
      !event.altKey &&
      !!selectedText() &&
      !!element.querySelector(".xterm-screen")?.contains(event.target as Node);
    if (contextPress) {
      suppress(event);
      return;
    }
    if (event.button === 0 && (event.metaKey || event.ctrlKey)) {
      // Selection-preserving hover suppression may have hidden this link from
      // xterm. Refresh its hover target before the native modified click.
      replay(new window.MouseEvent("mousemove", event), event.target!);
      return;
    }
    if (
      event.button !== 0 ||
      event.detail < 1 ||
      event.detail > 3 ||
      event.altKey ||
      event.shiftKey ||
      event.ctrlKey ||
      event.metaKey ||
      terminal.options.mouseEventsRequireAlt ||
      terminal.modes.mouseTrackingMode === "none" ||
      onHistoryScrollbar(event) ||
      !element.querySelector(".xterm-screen")?.contains(event.target as Node)
    ) {
      return;
    }
    suppress(event);
    press = event;
    if (event.detail === 1) onHistorySelection();
    if (event.detail > 1) {
      selecting = true;
      historySelecting = terminal.buffer.active.type === "alternate";
      if (historySelecting) onSelectionPending();
      replay(event, event.target!, !historySelecting);
    }
  };
  const onMouseMove = (event: MouseEvent) => {
    if (replaying) return;
    if (extendPress && event.buttons & 1) {
      suppress(event);
      return;
    }
    if (!press) {
      // Hover reports count as input in xterm and would clear a completed selection.
      if (
        !event.buttons &&
        !event.metaKey &&
        !event.ctrlKey &&
        terminal.hasSelection() &&
        element.contains(event.target as Node)
      ) {
        suppress(event);
      }
      return;
    }
    if (!(event.buttons & 1)) {
      cancel();
      return;
    }
    if (selecting) {
      updateEdgeScroll(event);
      return;
    }
    if (
      Math.hypot(event.clientX - press.clientX, event.clientY - press.clientY) <
      5
    ) {
      suppress(event);
      return;
    }
    selecting = true;
    // tmux owns alternate-screen history. Let it extend the selection and
    // auto-scroll at pane edges instead of selecting only xterm's visible rows,
    // unless the pane app is on its own alternate screen, where tmux history
    // belongs to the shell underneath and must stay hidden.
    const historySelection =
      terminal.buffer.active.type === "alternate" && !appScreenActive();
    historySelecting = historySelection;
    replay(press, press.target!, !historySelection);
    updateEdgeScroll(event);
  };
  const onContextMenu = (event: MouseEvent) => {
    if (!contextPress) {
      // The press went to tmux, which opens its own menu. Keep the browser menu
      // off it, and keep xterm from selecting the clicked word, which would
      // send the next right-click to the browser.
      if (
        !terminal.options.disableStdin &&
        terminal.modes.mouseTrackingMode !== "none" &&
        element.querySelector(".xterm-screen")?.contains(event.target as Node)
      )
        suppress(event);
      return;
    }
    const text = selectedText();
    const textarea = terminal.textarea;
    if (!text || !textarea) return;
    // Keep xterm from replacing the selection with the clicked word, and leave
    // the selected text under the pointer for the browser's Copy item.
    event.stopImmediatePropagation();
    const bounds = textarea.offsetParent?.getBoundingClientRect();
    const style = textarea.style.cssText;
    Object.assign(textarea.style, {
      left: `${event.clientX - (bounds?.left ?? 0) - 10}px`,
      top: `${event.clientY - (bounds?.top ?? 0) - 10}px`,
      width: "20px",
      height: "20px",
      zIndex: "1000",
    });
    textarea.value = text;
    textarea.focus();
    textarea.select();
    window.setTimeout(() => {
      textarea.style.cssText = style;
    }, 200);
  };
  const onMouseUp = (event: MouseEvent) => {
    if (event.button === 2 && contextPress && !replaying) {
      suppress(event);
      return;
    }
    if (event.button === 0 && extendPress && !replaying) {
      extendPress = false;
      suppress(event);
      return;
    }
    if (replaying || !press || event.button !== 0) return;
    stopEdgeScroll();
    if (historySelecting) {
      onSelectionPending();
      // xterm's document listener must receive the real release, even outside
      // the screen, so tmux can end its drag and cancel the edge-scroll timer.
      press = undefined;
      selecting = false;
      historySelecting = false;
      return;
    }
    suppress(event);
    try {
      if (!selecting) {
        replay(new window.MouseEvent("mousemove", press), press.target!);
        replay(press, press.target!);
      }
      replay(event, selecting ? document : event.target!);
    } finally {
      press = undefined;
      selecting = false;
    }
  };

  element.addEventListener("mousedown", onMouseDown, true);
  element.addEventListener("contextmenu", onContextMenu, true);
  document.addEventListener("mousemove", onMouseMove, true);
  document.addEventListener("mouseup", onMouseUp, true);
  window.addEventListener("blur", cancel);
  document.addEventListener("pointercancel", cancel);
  return () => {
    cancel();
    element.removeEventListener("mousedown", onMouseDown, true);
    element.removeEventListener("contextmenu", onContextMenu, true);
    document.removeEventListener("mousemove", onMouseMove, true);
    document.removeEventListener("mouseup", onMouseUp, true);
    window.removeEventListener("blur", cancel);
    document.removeEventListener("pointercancel", cancel);
  };
}
