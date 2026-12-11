import assert from "node:assert/strict";
import { test } from "node:test";
import {
  handleTerminalKey,
  pastesImageOnly,
  returnsToLive,
} from "../js/terminal_keyboard.ts";

function setup(overrides = {}, selection = "", applicationEscape = false) {
  const sent = [];
  const copied = [];
  const event = {
    key: "Enter",
    type: "keydown",
    shiftKey: true,
    ctrlKey: false,
    altKey: false,
    metaKey: false,
    isComposing: false,
    preventDefault() {
      this.defaultPrevented = true;
    },
    ...overrides,
  };
  const handled = handleTerminalKey(
    event,
    {
      input: (data) => sent.push(data),
      hasSelection: () => Boolean(selection),
      getSelection: () => selection,
    },
    async (text) => {
      copied.push(text);
    },
    applicationEscape,
  );
  return { handled, sent, copied, event };
}

test("Shift+Enter sends a modified Enter once and suppresses the plain Enter", () => {
  const result = setup();
  assert.equal(result.handled, false);
  assert.equal(result.event.defaultPrevented, true);
  assert.deepEqual(result.sent, ["\x1b[13;2u"]);
  assert.deepEqual(setup({ type: "keyup" }).sent, []);
  assert.deepEqual(setup({ type: "keypress" }).sent, []);
});

test("plain Esc sends the application escape sequence once when enabled", () => {
  const esc = (overrides = {}, applicationEscape = true) =>
    setup(
      { key: "Escape", shiftKey: false, ...overrides },
      "",
      applicationEscape,
    );
  const result = esc();
  assert.equal(result.handled, false);
  assert.equal(result.event.defaultPrevented, true);
  assert.deepEqual(result.sent, ["\x1bO["]);
  assert.deepEqual(esc({ type: "keyup" }).sent, []);
  for (const [overrides, enabled] of [
    [{}, false],
    [{ shiftKey: true }, true],
    [{ ctrlKey: true }, true],
    [{ altKey: true }, true],
    [{ metaKey: true }, true],
    [{ isComposing: true }, true],
  ]) {
    const plain = esc(overrides, enabled);
    assert.equal(plain.handled, true);
    assert.deepEqual(plain.sent, []);
  }
});

test("plain Enter, other modifier combinations and composition use xterm handling", () => {
  for (const overrides of [
    { shiftKey: false },
    { ctrlKey: true },
    { altKey: true },
    { metaKey: true },
    { isComposing: true },
    { key: "a" },
  ]) {
    const result = setup(overrides);
    assert.equal(result.handled, true);
    assert.deepEqual(result.sent, []);
    assert.equal(result.event.defaultPrevented, undefined);
  }
});

test("copy shortcuts copy a selection without sending terminal input", () => {
  for (const modifiers of [
    { metaKey: true },
    { ctrlKey: true, shiftKey: true },
  ]) {
    const result = setup(
      { key: "c", shiftKey: false, ...modifiers },
      "selected text",
    );
    assert.equal(result.handled, false);
    assert.deepEqual(result.copied, ["selected text"]);
    assert.deepEqual(result.sent, []);
    assert.deepEqual(setup({ key: "c", ...modifiers }).copied, []);
  }
});

test("unmodified Esc and Enter return to live output", () => {
  const key = (key, modifiers = {}) => ({
    key,
    ctrlKey: false,
    altKey: false,
    metaKey: false,
    shiftKey: false,
    ...modifiers,
  });
  assert.equal(returnsToLive(key("Escape")), true);
  assert.equal(returnsToLive(key("Enter")), true);
  assert.equal(returnsToLive(key("q")), false);
  for (const modifier of ["ctrlKey", "altKey", "metaKey", "shiftKey"])
    assert.equal(returnsToLive(key("Enter", { [modifier]: true })), false);
});

test("only a paste with an image and no text counts as an image paste", () => {
  const clipboard = (text, items) => ({
    getData: (type) => (type === "text/plain" ? text : ""),
    items,
  });
  const image = { kind: "file", type: "image/png" };
  assert.equal(pastesImageOnly(clipboard("", [image])), true);
  assert.equal(pastesImageOnly(clipboard("caption", [image])), false);
  assert.equal(pastesImageOnly(clipboard("", [])), false);
  assert.equal(
    pastesImageOnly(clipboard("", [{ kind: "file", type: "application/pdf" }])),
    false,
  );
  assert.equal(pastesImageOnly(null), false);
});
