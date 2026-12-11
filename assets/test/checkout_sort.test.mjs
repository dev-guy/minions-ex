import { test } from "node:test";
import assert from "node:assert/strict";
import {
  compareColumns,
  compareCheckouts,
  toggleCheckoutSort,
} from "../js/checkout_sort.ts";

const rows = [
  { priority: null, checkout: "x1", ticket: null, path: "/x1" },
  { priority: 2, checkout: "x10", ticket: "PROJ-10", path: "/x10" },
  { priority: 1, checkout: "x3", ticket: "PROJ-3", path: "/x3" },
  { priority: 2, checkout: "x2", ticket: "PROJ-2", path: "/x2" },
];
const sortedNames = (sorts) =>
  [...rows]
    .sort((a, b) => compareCheckouts(a, b, sorts))
    .map((row) => row.checkout);

test("priority sorting keeps unprioritized rows last in either direction", () => {
  assert.deepEqual(
    sortedNames([
      { key: "priority", descending: false },
      { key: "checkout", descending: false },
    ]),
    ["x3", "x2", "x10", "x1"],
  );
  assert.deepEqual(
    sortedNames([
      { key: "priority", descending: true },
      { key: "checkout", descending: true },
    ]),
    ["x10", "x2", "x3", "x1"],
  );
});

test("checkout and ticket sorting use natural numeric order", () => {
  assert.deepEqual(sortedNames([{ key: "checkout", descending: false }]), [
    "x1",
    "x2",
    "x3",
    "x10",
  ]);
  assert.deepEqual(sortedNames([{ key: "ticket", descending: true }]), [
    "x10",
    "x3",
    "x2",
    "x1",
  ]);
});

test("shift-click adds, reverses and removes a sort while preserving precedence", () => {
  let sorts = toggleCheckoutSort([], "priority", false);
  sorts = toggleCheckoutSort(sorts, "checkout", true);
  assert.deepEqual(sorts, [
    { key: "priority", descending: false },
    { key: "checkout", descending: false },
  ]);
  sorts = toggleCheckoutSort(sorts, "checkout", true);
  assert.deepEqual(sorts[1], { key: "checkout", descending: true });
  sorts = toggleCheckoutSort(sorts, "checkout", true);
  assert.deepEqual(sorts, [{ key: "priority", descending: false }]);
  assert.deepEqual(toggleCheckoutSort(sorts, "ticket", false), [
    { key: "ticket", descending: false },
  ]);
});

test("active work remains above unused checkouts even when all priorities are unset", () => {
  const active = { ...rows[0], reserved: true };
  const unused = { ...rows[1], priority: null, reserved: false };
  assert.equal(
    compareCheckouts(active, unused, [{ key: "checkout", descending: true }]),
    -1,
  );
});

test("last terminal use sorts chronologically in both directions with unused terminals last", () => {
  const workspaces = [
    { ...rows[0], terminalUsage: null },
    { ...rows[1], terminalUsage: Date.parse("2026-11-10T23:59:00Z") },
    { ...rows[2], terminalUsage: Date.parse("2026-11-11T00:01:00Z") },
    { ...rows[3], terminalUsage: Date.parse("2026-11-10T12:00:00Z") },
  ];
  const sorted = (descending) =>
    [...workspaces]
      .sort((a, b) =>
        compareCheckouts(a, b, [{ key: "terminalUsage", descending }]),
      )
      .map((workspace) => workspace.checkout);
  assert.deepEqual(sorted(false), ["x2", "x10", "x3", "x1"]);
  assert.deepEqual(sorted(true), ["x3", "x10", "x2", "x1"]);
});

test("column sorting applies each sort in order and ties at zero", () => {
  const sessions = [
    { user: "b", status: "Running", key: "1" },
    { user: "a", status: "Stopped", key: "2" },
    { user: "a", status: "Running", key: "3" },
    { user: null, status: "Running", key: "4" },
  ];
  const sorts = [
    { key: "user", descending: false },
    { key: "status", descending: true },
  ];
  assert.deepEqual(
    [...sessions]
      .sort((a, b) => compareColumns(a, b, sorts))
      .map((session) => session.key),
    ["2", "3", "1", "4"],
  );
  assert.equal(compareColumns(sessions[0], sessions[0], sorts), 0);
});
