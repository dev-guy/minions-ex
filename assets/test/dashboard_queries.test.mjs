import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import { QueryClient } from "@tanstack/react-query";
import { loadDashboard } from "../js/api.ts";

let cache;
let calls;
let originalFetch;
let originalDocument;
const options = {
  offset: 0,
  search: "",
  workflowStatus: "",
  selected: null,
  ticketsVisible: false,
  expandedDirectory: null,
};
const item = { id: "work-1", ticketId: "ticket-1", additionalTickets: [] };
const ticket = { id: "ticket-1", identifier: "TEST-1" };

beforeEach(() => {
  calls = [];
  cache = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  originalFetch = globalThis.fetch;
  originalDocument = globalThis.document;
  globalThis.document = { querySelector: () => null };
  globalThis.fetch = async (_url, init) => {
    const payload = JSON.parse(init.body);
    calls.push(payload);
    const data =
      {
        ticket_cycle_options: [{ cycle: "Cycle 15" }, { cycle: null }],
        list_tickets: { results: [ticket], count: 1, hasMore: false },
        list_working_directories: [{ id: "directory-1", removedAt: null }],
        list_work_items: [item],
        list_reservations: [
          { directoryId: "directory-1", workItemId: "work-1" },
        ],
        get_tickets: [ticket],
        recommendations: {},
        user_session: { email: "test@example.test" },
      }[payload.action] ?? [];
    return Response.json({ success: true, data });
  };
});
afterEach(() => {
  cache.clear();
  globalThis.fetch = originalFetch;
  globalThis.document = originalDocument;
});
const count = (action) => calls.filter((call) => call.action === action).length;

test("workspace refreshes reuse reference data and omit ticket pages, history and Git writes", async () => {
  const first = await loadDashboard(cache, options);
  assert.equal(first.tickets[0].identifier, "TEST-1");
  await loadDashboard(cache, options);
  assert.equal(count("list_work_items"), 2);
  for (const action of [
    "list_repositories",
    "list_scan_roots",
    "list_integrations",
    "user_session",
    "list_agent_settings",
  ]) {
    assert.equal(count(action), 1, action);
  }
  for (const action of [
    "list_tickets",
    "list_workflow_events",
    "list_review_cycles",
    "refresh_git_state",
  ]) {
    assert.equal(count(action), 0, action);
  }
});

test("ticket pages load only when visible and retain their pagination and filters", async () => {
  const data = await loadDashboard(cache, {
    ...options,
    ticketsVisible: true,
    offset: 25,
    search: "filter",
    ticketOptions: { sort: ["directory"] },
  });
  assert.equal(data.ticketPage.count, 1);
  assert.deepEqual(data.ticketPage.cycleOptions, ["Cycle 15"]);
  const request = calls.find((call) => call.action === "list_tickets");
  assert.equal(request.page.offset, 25);
  assert.equal(request.input.search, "filter");
  assert.deepEqual(request.input.sort, ["directory"]);
  await loadDashboard(cache, {
    ...options,
    ticketsVisible: true,
    offset: 25,
    search: "filter",
    ticketOptions: { sort: ["directory"] },
  });
  assert.equal(count("list_tickets"), 1);
});

test("opening directory or ticket details loads only the relevant history", async () => {
  await loadDashboard(cache, { ...options, expandedDirectory: "directory-1" });
  const history = calls.filter((call) =>
    ["list_workflow_events", "list_review_cycles"].includes(call.action),
  );
  assert.equal(history.length, 2);
  for (const call of history)
    assert.deepEqual(call.filter, { workItemId: { in: ["work-1"] } });
  await loadDashboard(cache, { ...options, selected: "ticket-1" });
  assert.equal(count("list_workflow_events"), 1);
  assert.equal(count("list_tickets"), 0);
});

test("mutation invalidation refreshes cached settings and history", async () => {
  await loadDashboard(cache, { ...options, expandedDirectory: "directory-1" });
  await cache.invalidateQueries({ queryKey: ["dashboard"] });
  await loadDashboard(cache, { ...options, expandedDirectory: "directory-1" });
  assert.equal(count("list_agent_settings"), 2);
  assert.equal(count("list_workflow_events"), 2);
});

test("ticket filters and sorting have independent cache entries and reach the server", async () => {
  for (const ticketOptions of [
    {
      linearStatus: "Todo",
      cycle: "Cycle 15",
      archived: false,
      sort: ["assignee"],
    },
    {
      linearStatus: "Done",
      cycle: "__none__",
      archived: true,
      sort: ["-cycle", "identifier"],
    },
  ]) {
    await loadDashboard(cache, {
      ...options,
      ticketsVisible: true,
      ticketOptions,
    });
    const request = calls
      .filter((call) => call.action === "list_tickets")
      .at(-1);
    for (const [key, value] of Object.entries(ticketOptions))
      assert.deepEqual(request.input[key], value);
  }
  assert.equal(count("list_tickets"), 2);
});
