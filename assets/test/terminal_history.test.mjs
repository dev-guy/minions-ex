import assert from "node:assert/strict";
import { test } from "node:test";
import {
  addTerminalVisit,
  readTerminalHistory,
  recordTerminalVisit,
} from "../js/terminal_history.ts";

const visit = (sessionId, visitedAt = 1) => ({
  sessionId,
  kind: "shell",
  checkoutId: "checkout",
  checkoutName: "minions",
  path: "/tools/minions",
  name: "Server",
  ticket: { identifier: "PROJ-123" },
  visitedAt,
});

test("history keeps the last 20 distinct sessions and moves revisits to the front", () => {
  let history = [];
  for (let i = 0; i < 22; i++)
    history = addTerminalVisit(history, visit(String(i), i));
  assert.deepEqual(
    history.map((entry) => entry.sessionId),
    Array.from({ length: 20 }, (_, i) => String(21 - i)),
  );
  history = addTerminalVisit(history, { ...visit("5", 20), name: "Renamed" });
  assert.equal(history.length, 20);
  assert.equal(history[0].name, "Renamed");
  assert.equal(history[0].visitedAt, 20);
  assert.equal(history.filter((entry) => entry.sessionId === "5").length, 1);
  assert.equal(history[0].ticket.identifier, "PROJ-123");
});

test("history survives reloads, rejects invalid entries and tolerates unavailable storage", () => {
  let value = null;
  globalThis.localStorage = {
    getItem: () => value,
    setItem: (_key, next) => {
      value = next;
    },
  };
  globalThis.window = new EventTarget();
  recordTerminalVisit(visit("shell"));
  assert.equal(readTerminalHistory()[0].sessionId, "shell");
  assert.ok(readTerminalHistory()[0].visitedAt > 1);
  value = JSON.stringify([
    null,
    {},
    { ...visit("bad"), visitedAt: "yesterday" },
    visit("good"),
  ]);
  assert.deepEqual(
    readTerminalHistory().map((entry) => entry.sessionId),
    ["good"],
  );
  value = JSON.stringify(
    Array.from({ length: 22 }, (_, i) => visit(String(i))),
  );
  assert.equal(readTerminalHistory().length, 20);
  value = "invalid json";
  assert.deepEqual(readTerminalHistory(), []);
  globalThis.localStorage.getItem = () => {
    throw new Error("Storage blocked");
  };
  assert.deepEqual(readTerminalHistory(), []);
  globalThis.localStorage.setItem = () => {
    throw new Error("Storage blocked");
  };
  assert.doesNotThrow(() => recordTerminalVisit(visit("shell")));
});

test("visits saved before the Checkouts rename keep their checkout", () => {
  const { checkoutId, checkoutName, ...rest } = visit("old");
  globalThis.localStorage = {
    getItem: () =>
      JSON.stringify([
        { ...rest, directoryId: checkoutId, directoryName: checkoutName },
      ]),
    setItem: () => {},
  };
  assert.deepEqual(readTerminalHistory(), [visit("old")]);
});
