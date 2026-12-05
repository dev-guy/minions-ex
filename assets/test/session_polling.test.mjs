import assert from "node:assert/strict";
import { test } from "node:test";

// Initialize React Query with browser timers so this exercises its real polling lifecycle.
globalThis.window = { addEventListener() {}, removeEventListener() {} };
globalThis.document = { querySelector: () => null, visibilityState: "visible" };
const { QueryClient, QueryObserver, focusManager } =
  await import("@tanstack/react-query");
const { sessionSnapshotOptions } = await import("../js/workspace_sessions.ts");
const flush = () => new Promise((resolve) => setImmediate(resolve));

test("one session poll serves every row, slows when idle, pauses when hidden and refreshes on return", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout", "setInterval", "Date"] });
  const client = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  const originalFetch = globalThis.fetch;
  let calls = 0;
  let active = true;
  globalThis.fetch = async (_url, init) => {
    calls++;
    assert.equal(JSON.parse(init.body).input.operation, "workspace_sessions");
    return Response.json({
      success: true,
      data: {
        runs: active ? [{ status: "running", closed: false }] : [],
        terminals: [],
        occupied_directories: [],
      },
    });
  };
  client.mount();
  focusManager.setFocused(true);
  const observers = [true, false, false, false].map(
    (poll) => new QueryObserver(client, sessionSnapshotOptions(poll)),
  );
  const unsubscribe = observers.map((observer) => observer.subscribe(() => {}));
  try {
    await flush();
    assert.equal(calls, 1);
    t.mock.timers.tick(5_000);
    await flush();
    assert.equal(calls, 2);
    active = false;
    t.mock.timers.tick(5_000);
    await flush();
    assert.equal(calls, 3);
    t.mock.timers.tick(59_999);
    await flush();
    assert.equal(calls, 3);
    t.mock.timers.tick(1);
    await flush();
    assert.equal(calls, 4);
    focusManager.setFocused(false);
    t.mock.timers.tick(120_000);
    await flush();
    assert.equal(calls, 4);
    focusManager.setFocused(true);
    await flush();
    assert.equal(calls, 5);
    observers[0].setOptions(sessionSnapshotOptions(true, false));
    t.mock.timers.tick(120_000);
    await flush();
    assert.equal(
      calls,
      5,
      "row subscriptions must not keep polling after leaving the view",
    );
  } finally {
    unsubscribe.forEach((stop) => stop());
    observers.forEach((observer) => observer.destroy());
    client.unmount();
    client.clear();
    globalThis.fetch = originalFetch;
    focusManager.setFocused(undefined);
  }
});
