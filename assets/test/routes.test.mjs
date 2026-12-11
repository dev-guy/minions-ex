import { test } from "node:test";
import assert from "node:assert/strict";
import {
  documentPath,
  legacyHashPath,
  legacyPath,
  parseDocumentPath,
  parseRoute,
  parseSessionPath,
  routePath,
  sessionPath,
} from "../js/routes.ts";

const settingsTabs = [
  "roots",
  "guide",
  "linear",
  "git",
  "terminal",
  "session",
  "prompt",
  "refresh",
];
const parse = (path) => parseRoute(path, settingsTabs);

test("each page and tab reads back from the path it writes", () => {
  const routes = [
    { view: "documents" },
    { view: "plans" },
    { view: "plans", tab: "edit" },
    { view: "plans", planId: "p1" },
    { view: "plans", tab: "edit", planId: "p1" },
    { view: "work" },
    { view: "work", ticket: "REV-1206" },
    { view: "work", checkoutId: "d1" },
    { view: "tickets", tab: "tracked" },
    { view: "tickets", tab: "search" },
    { view: "tickets", tab: "tracked", ticket: "REV-7" },
    { view: "checkouts", tab: "checkouts" },
    { view: "settings", tab: "roots" },
    { view: "checkouts", tab: "removed" },
    { view: "checkouts", tab: "checkouts", checkoutId: "d1" },
    { view: "pullRequests" },
    { view: "pullRequests", checkoutId: "d1" },
    { view: "tmux" },
    { view: "settings", tab: "linear" },
    { view: "settings", tab: "git" },
    { view: "settings", tab: "session" },
    { view: "guide" },
  ];
  for (const route of routes) assert.deepEqual(parse(routePath(route)), route);
});

test("settings tabs use their labels in the path", () => {
  assert.equal(routePath({ view: "settings", tab: "git" }), "/settings/github");
  assert.equal(
    routePath({ view: "settings", tab: "session" }),
    "/settings/sign-in",
  );
  assert.equal(
    routePath({ view: "settings", tab: "prompt" }),
    "/settings/prompts",
  );
  // The path before the tab was renamed still opens it.
  assert.deepEqual(parse("/settings/prompt"), {
    view: "settings",
    tab: "prompt",
  });
  assert.equal(routePath({ view: "settings", tab: "linear" }), "/settings");
});

test("unknown paths and tabs fall back to a page that exists", () => {
  assert.deepEqual(parse("/"), { view: "documents" });
  assert.deepEqual(parse("/nowhere"), { view: "documents" });
  assert.deepEqual(parse("/settings/nope"), {
    view: "settings",
    tab: "linear",
  });
});

test("ticket identifiers and ids are encoded in the path", () => {
  const path = routePath({ view: "work", ticket: "A B/C" });
  assert.equal(path, "/workspace/tickets/A%20B%2FC");
  assert.deepEqual(parse(path), { view: "work", ticket: "A B/C" });
});

test("document paths carry the full page and the version", () => {
  const location = { documentId: "doc", full: true, versionId: "v1" };
  const path = documentPath(location);
  assert.equal(path, "/documents/doc/full/versions/v1");
  assert.deepEqual(parseDocumentPath(path), location);
  assert.equal(documentPath({}), "/documents");
  assert.deepEqual(parseDocumentPath("/documents/doc"), {
    documentId: "doc",
    full: false,
    versionId: undefined,
  });
  assert.equal(parseDocumentPath("/workspace"), null);
});

test("session paths name the kind and id", () => {
  assert.equal(
    sessionPath({ kind: "shell", sessionId: "s1" }),
    "/sessions/shell/s1",
  );
  assert.equal(
    sessionPath({ kind: "agent", sessionId: "a1" }),
    "/sessions/harness/a1",
  );
  for (const path of ["/sessions/harness/a1", "/sessions/agent/a1"])
    assert.deepEqual(parseSessionPath(path), {
      kind: "agent",
      sessionId: "a1",
    });
  assert.equal(parseSessionPath("/sessions"), null);
  assert.equal(parseSessionPath("/sessions/other/x"), null);
  assert.deepEqual(parse("/sessions/harness/a1"), { view: "tmux" });
});

test("links from before paths map to their path", () => {
  assert.equal(legacyHashPath("#workspace"), "/workspace");
  assert.equal(
    legacyHashPath("#workspace?ticket=REV-1"),
    "/workspace/tickets/REV-1",
  );
  assert.equal(
    legacyHashPath("#workspace-directory-d1"),
    "/workspace/checkouts/d1",
  );
  assert.equal(legacyHashPath("#directories-directory-d1"), "/checkouts/d1");
  assert.equal(legacyHashPath("#elsewhere"), null);
  assert.equal(legacyHashPath(""), null);
});

test("plan paths name the plan", () => {
  assert.equal(routePath({ view: "plans", planId: "p1" }), "/plans/p1");
  assert.equal(
    routePath({ view: "plans", tab: "edit", planId: "p1" }),
    "/plans/p1/tickets",
  );
  assert.equal(routePath({ view: "plans", tab: "edit" }), "/plans/tickets");
});

test("paths from before Checkouts and Settings → Directories map to their path", () => {
  assert.equal(legacyPath("/directories/roots"), "/settings/directories");
  assert.equal(
    legacyPath("/settings/root-directories"),
    "/settings/directories",
  );
  assert.equal(legacyPath("/directories"), "/checkouts");
  assert.equal(legacyPath("/directories/removed"), "/checkouts/removed");
  assert.equal(legacyPath("/directories/d1"), "/checkouts/d1");
  assert.equal(
    legacyPath("/workspace/directories/d1"),
    "/workspace/checkouts/d1",
  );
  assert.equal(legacyPath("/checkouts/d1"), null);
  assert.equal(
    routePath({ view: "settings", tab: "roots" }),
    "/settings/directories",
  );
});
