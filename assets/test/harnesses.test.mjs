import { test } from "node:test";
import assert from "node:assert/strict";
import {
  harnessColor,
  harnessLabel,
  harnessList,
} from "../js/harness_label.ts";

const harnesses = [
  { key: "claude", label: "Claude" },
  { key: "antigravity", label: "Antigravity" },
];

test("a known key shows its label", () => {
  assert.equal(harnessLabel(harnesses, "antigravity"), "Antigravity");
});

test("an unknown key shows itself, never another harness", () => {
  assert.equal(harnessLabel(harnesses, "codex"), "codex");
  assert.equal(harnessLabel(undefined, "beta"), "beta");
});

test("a chip takes its harness's color, and an unknown key is slate", () => {
  const rows = [{ key: "antigravity", label: "Antigravity", color: "teal" }];
  assert.equal(harnessColor(rows, "antigravity"), "teal");
  assert.equal(harnessColor(rows, "beta"), "slate");
  assert.equal(harnessColor(undefined, "codex"), "slate");
});

test("enabled harnesses read as a list", () => {
  const row = (label, enabled = true) => ({ key: label, label, enabled });
  assert.equal(
    harnessList([row("Claude"), row("Codex"), row("Antigravity")]),
    "Claude, Codex and Antigravity",
  );
  assert.equal(
    harnessList([row("Claude"), row("Codex", false), row("Antigravity")]),
    "Claude and Antigravity",
  );
  assert.equal(harnessList([row("Codex")]), "Codex");
  assert.equal(harnessList([row("Codex", false)]), "");
  assert.equal(harnessList(undefined), "");
});
