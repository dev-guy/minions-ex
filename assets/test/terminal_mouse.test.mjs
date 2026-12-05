import assert from "node:assert/strict";
import { test } from "node:test";
import { attachTerminalDragSelection } from "../js/terminal_mouse.ts";

function setup(platform = "MacIntel", selectedText = () => "") {
  class MouseEvent {
    constructor(type, init = {}) {
      Object.assign(
        this,
        {
          type,
          button: 0,
          buttons: 0,
          detail: 1,
          clientX: 10,
          clientY: 10,
          metaKey: false,
          ctrlKey: false,
          altKey: false,
          shiftKey: false,
        },
        init,
      );
      this.type = type;
    }
    preventDefault() {
      this.defaultPrevented = true;
    }
    stopImmediatePropagation() {
      this.stopped = true;
    }
  }
  const surface = () => ({
    listeners: new Map(),
    addEventListener(type, handler) {
      this.listeners.set(type, handler);
    },
    removeEventListener(type) {
      this.listeners.delete(type);
    },
  });
  const document = surface();
  const timers = new Map();
  let nextTimer = 0;
  const window = {
    ...surface(),
    navigator: { platform },
    MouseEvent,
    setInterval(callback) {
      timers.set(++nextTimer, callback);
      return nextTimer;
    },
    clearInterval(id) {
      timers.delete(id);
    },
    setTimeout(callback) {
      timers.set(++nextTimer, callback);
      return nextTimer;
    },
  };
  document.defaultView = window;
  const target = {};
  const element = {
    ...surface(),
    ownerDocument: document,
    contains: (node) => node === target,
    querySelector: () => ({
      contains: (node) => node === target,
      getBoundingClientRect: () => ({
        left: 0,
        right: 800,
        width: 800,
        top: 0,
        bottom: 240,
        height: 240,
      }),
    }),
  };
  const received = [];
  target.dispatchEvent = (event) => dispatch(event);
  document.dispatchEvent = (event) => received.push(event);
  function dispatch(event) {
    event.target = target;
    const handler = ["mousedown", "contextmenu"].includes(event.type)
      ? element
      : document;
    handler.listeners.get(event.type)?.(event);
    if (!event.stopped) received.push(event);
    return event;
  }
  const input = [];
  const terminal = {
    element,
    options: {},
    modes: { mouseTrackingMode: "any" },
    cols: 80,
    rows: 24,
    input: (data) => input.push(data),
    buffer: { active: { type: "alternate" } },
    hasSelection: () => true,
    textarea: {
      value: "",
      style: { cssText: "" },
      offsetParent: { getBoundingClientRect: () => ({ left: 0, top: 0 }) },
      focus() {},
      select() {
        this.selected = this.value;
      },
    },
  };
  const detach = attachTerminalDragSelection(
    terminal,
    undefined,
    undefined,
    selectedText,
  );
  return {
    dispatch: (type, init) => dispatch(new MouseEvent(type, init)),
    received,
    detach,
    terminal,
    input,
    tick: () => [...timers.values()].forEach((callback) => callback()),
    signal: (type) =>
      (type === "blur" ? window : document).listeners.get(type)?.(),
  };
}

test("dragging tmux text reaches its history selection without forced modifiers", () => {
  const { dispatch, received, detach } = setup();
  dispatch("mousedown", { buttons: 1 });
  dispatch("mousemove", { clientY: 80, buttons: 1 });
  const release = dispatch("mouseup", { clientY: 900 });
  assert.deepEqual(
    received.map((event) => event.type),
    ["mousedown", "mousemove", "mouseup"],
  );
  assert.ok(received.every((event) => !event.altKey && !event.shiftKey));
  assert.equal(
    received.at(-1),
    release,
    "xterm receives the original release outside the terminal",
  );
  assert.equal(release.stopped, undefined);
  detach();
});

test("normal-buffer drags keep xterm text selection", () => {
  const { dispatch, received, detach, terminal } = setup();
  terminal.buffer.active.type = "normal";
  dispatch("mousedown", { buttons: 1 });
  dispatch("mousemove", { clientY: 80, buttons: 1 });
  assert.equal(received[0].altKey, true);
  dispatch("mouseup", { clientY: 80 });
  detach();
});

test("tmux history scrollbar receives the original drag without text selection", () => {
  const { dispatch, received, detach } = setup();
  const down = dispatch("mousedown", { clientX: 795, buttons: 1 });
  dispatch("mousemove", { clientX: 795, clientY: 60, buttons: 1 });
  dispatch("mouseup", { clientX: 795, clientY: 60 });
  assert.equal(down.defaultPrevented, undefined);
  assert.deepEqual(
    received.map((event) => event.type),
    ["mousedown", "mousemove", "mouseup"],
  );
  assert.ok(received.every((event) => !event.altKey && !event.shiftKey));
  detach();
});

for (const modifier of ["metaKey", "ctrlKey"]) {
  test(`${modifier} hover and click reach xterm after text selection`, () => {
    const { dispatch, received, detach } = setup();
    dispatch("mousemove");
    assert.equal(received.length, 0, "ordinary hover preserves selected text");

    const hover = dispatch("mousemove", { [modifier]: true });
    assert.equal(hover.stopped, undefined);
    received.length = 0;

    const down = dispatch("mousedown", { [modifier]: true, buttons: 1 });
    const up = dispatch("mouseup", { [modifier]: true });
    assert.deepEqual(
      received.map((event) => event.type),
      ["mousemove", "mousedown", "mouseup"],
    );
    assert.equal(received[1], down, "keep the original modified press");
    assert.equal(received[2], up, "keep the original modified release");
    assert.ok(received.every((event) => event[modifier]));
    assert.equal(down.defaultPrevented, undefined);
    assert.equal(up.defaultPrevented, undefined);
    detach();
  });
}

for (const platform of ["MacIntel", "Linux x86_64"]) {
  test(`${platform} still routes double-clicks to word selection`, () => {
    const { dispatch, received, detach, terminal } = setup(platform);
    terminal.buffer.active.type = "normal";
    dispatch("mousedown", { detail: 2, buttons: 1 });
    dispatch("mouseup", { detail: 2 });
    assert.equal(received[0].type, "mousedown");
    assert.equal(received[0].detail, 2);
    assert.equal(
      received[0][platform === "MacIntel" ? "altKey" : "shiftKey"],
      true,
    );
    assert.equal(received[1].type, "mouseup");
    detach();
  });
}

test("tmux double-clicks select words using the original wrapped history", () => {
  const { dispatch, received, detach } = setup();
  dispatch("mousedown", { detail: 2, buttons: 1 });
  const release = dispatch("mouseup", { detail: 2 });
  assert.equal(received[0].detail, 2);
  assert.equal(received[0].altKey, false);
  assert.equal(received[0].shiftKey, false);
  assert.equal(received.at(-1), release);
  detach();
});

test("a single unmodified click still reaches the running application", () => {
  const { dispatch, received, detach } = setup();
  dispatch("mousedown", { buttons: 1 });
  assert.equal(received.length, 0);
  dispatch("mouseup");
  assert.deepEqual(
    received.map((event) => event.type),
    ["mousemove", "mousedown", "mouseup"],
  );
  assert.ok(received.every((event) => !event.altKey && !event.shiftKey));
  detach();
});

for (const [edge, clientY, row] of [
  ["above", -40, 1],
  ["below", 300, 24],
]) {
  test(`held drag ${edge} viewport keeps reporting while stationary and after sideways motion`, () => {
    const { dispatch, input, tick, detach } = setup();
    dispatch("mousedown", { buttons: 1 });
    dispatch("mousemove", { clientX: 20, clientY, buttons: 1 });
    tick();
    tick();
    const insideRow = row === 1 ? 2 : 23;
    const report = `\x1b[<32;3;${insideRow}M\x1b[<32;3;${row}M`;
    assert.deepEqual(input, [report, report]);
    dispatch("mousemove", { clientX: 60, clientY, buttons: 1 });
    tick();
    tick();
    assert.equal(input.at(-1), `\x1b[<32;7;${insideRow}M\x1b[<32;7;${row}M`);
    assert.equal(input.at(-2), input.at(-1));
    dispatch("mouseup", { clientY });
    const count = input.length;
    tick();
    assert.equal(input.length, count, "release stops edge reports");
    detach();
  });
}

for (const stop of [
  "inside",
  "buttons lost",
  "blur",
  "pointercancel",
  "detach",
  "view only",
]) {
  test(`edge reports stop on ${stop}`, () => {
    const { dispatch, input, tick, signal, detach, terminal } = setup();
    dispatch("mousedown", { buttons: 1 });
    dispatch("mousemove", { clientY: -20, buttons: 1 });
    tick();
    assert.equal(input.length, 1);
    if (stop === "inside") dispatch("mousemove", { clientY: 100, buttons: 1 });
    else if (stop === "buttons lost") dispatch("mousemove", { clientY: -20 });
    else if (stop === "detach") detach();
    else if (stop === "view only") terminal.options.disableStdin = true;
    else signal(stop);
    tick();
    tick();
    assert.equal(input.length, 1);
    detach();
  });
}

test("normal-buffer selection uses xterm's own edge scrolling", () => {
  const { dispatch, input, tick, detach, terminal } = setup();
  terminal.buffer.active.type = "normal";
  dispatch("mousedown", { buttons: 1 });
  dispatch("mousemove", { clientY: -20, buttons: 1 });
  tick();
  assert.deepEqual(input, []);
  dispatch("mouseup");
  detach();
});

test("right-click on a selection opens the browser menu with the selected text", () => {
  const { dispatch, received, input, terminal } = setup(
    "MacIntel",
    () => "two\nlines",
  );
  const press = dispatch("mousedown", { button: 2, buttons: 2 });
  const menu = dispatch("contextmenu", { button: 2, clientX: 40, clientY: 50 });
  const release = dispatch("mouseup", { button: 2 });
  assert.ok(press.defaultPrevented && press.stopped);
  assert.ok(release.defaultPrevented && release.stopped);
  assert.ok(menu.stopped && !menu.defaultPrevented);
  assert.equal(terminal.textarea.selected, "two\nlines");
  assert.equal(terminal.textarea.style.left, "30px");
  assert.deepEqual(received, []);
  assert.deepEqual(input, []);
});

test("right-click without a selection opens only tmux's menu", () => {
  const { dispatch, received, terminal } = setup();
  dispatch("mousedown", { button: 2, buttons: 2 });
  const menu = dispatch("contextmenu", { button: 2 });
  dispatch("mouseup", { button: 2 });
  assert.ok(menu.defaultPrevented && menu.stopped);
  assert.deepEqual(
    received.map((event) => event.type),
    ["mousedown", "mouseup"],
  );
  assert.equal(terminal.textarea.selected, undefined);
});

test("alt+right-click on a selection still opens tmux's menu", () => {
  const { dispatch, received, terminal } = setup("MacIntel", () => "text");
  dispatch("mousedown", { button: 2, buttons: 2, altKey: true });
  const menu = dispatch("contextmenu", { button: 2, altKey: true });
  dispatch("mouseup", { button: 2, altKey: true });
  assert.ok(menu.defaultPrevented);
  assert.deepEqual(
    received.map((event) => event.type),
    ["mousedown", "mouseup"],
  );
  assert.equal(terminal.textarea.selected, undefined);
});

test("right-click goes to the browser when the terminal is view only", () => {
  const { dispatch, terminal } = setup();
  terminal.options.disableStdin = true;
  dispatch("mousedown", { button: 2, buttons: 2 });
  const menu = dispatch("contextmenu", { button: 2 });
  assert.ok(!menu.defaultPrevented && !menu.stopped);
});

for (const platform of ["MacIntel", "Win32"]) {
  test(`${platform} shift-click reports a shift press to tmux to extend its history selection`, () => {
    const { dispatch, received, input, detach } = setup(platform);
    const down = dispatch("mousedown", {
      shiftKey: true,
      buttons: 1,
      clientX: 195,
      clientY: 115,
    });
    dispatch("mousemove", { shiftKey: true, buttons: 1, clientX: 300 });
    dispatch("mouseup", { shiftKey: true, clientX: 300 });
    assert.equal(down.stopped, true);
    assert.deepEqual(received, [], "xterm sees none of the gesture");
    assert.deepEqual(input, ["\x1b[<4;20;12M\x1b[<4;20;12m"]);
    detach();
  });
}

test("shift-click keeps xterm selection outside tmux history", () => {
  const { dispatch, received, input, detach, terminal } = setup("Win32");
  terminal.buffer.active.type = "normal";
  dispatch("mousedown", { shiftKey: true, buttons: 1 });
  dispatch("mouseup", { shiftKey: true });
  assert.deepEqual(input, []);
  assert.deepEqual(
    received.map((event) => event.type),
    ["mousedown", "mouseup"],
  );
  detach();
});
