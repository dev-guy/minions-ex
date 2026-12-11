import { useSyncExternalStore } from "react";

// The app's address is a path; no hashes or query strings. Each page, tab and
// linked selection has a path, so links can be shared, reloads keep the page,
// and Back and Forward move between pages.

export type View =
  | "work"
  | "tickets"
  | "checkouts"
  | "pullRequests"
  | "tmux"
  | "documents"
  | "plans"
  | "settings"
  | "guide";

export type TicketsTab = "tracked" | "search";
export type CheckoutsTab = "checkouts" | "removed";
export type PlansTab = "queue" | "edit";

export type Route =
  | { view: "documents" }
  | { view: "plans"; tab?: PlansTab; planId?: string }
  | { view: "work"; ticket?: string; checkoutId?: string }
  | { view: "tickets"; tab: TicketsTab; ticket?: string }
  | { view: "checkouts"; tab: CheckoutsTab; checkoutId?: string }
  | { view: "pullRequests"; checkoutId?: string }
  | { view: "tmux" }
  | { view: "settings"; tab: string }
  | { view: "guide" };

const VIEW_PATHS: Record<View, string> = {
  documents: "/documents",
  plans: "/plans",
  work: "/workspace",
  tickets: "/tickets",
  checkouts: "/checkouts",
  pullRequests: "/pull-requests",
  tmux: "/sessions",
  settings: "/settings",
  guide: "/guide",
};

// Settings tabs whose path segment differs from their id, named after their labels.
const SETTINGS_SEGMENTS: Record<string, string> = {
  roots: "directories",
  git: "github",
  session: "sign-in",
  prompt: "prompts",
};
const SETTINGS_IDS = Object.fromEntries(
  Object.entries(SETTINGS_SEGMENTS).map(([id, segment]) => [segment, id]),
);
export const DEFAULT_SETTINGS_TAB = "linear";

const segment = (value: string) => encodeURIComponent(value);
function decodeSegment(part: string) {
  try {
    return decodeURIComponent(part);
  } catch {
    return part;
  }
}

export function routePath(route: Route): string {
  switch (route.view) {
    case "work":
      if (route.ticket) return `/workspace/tickets/${segment(route.ticket)}`;
      if (route.checkoutId)
        return `/workspace/checkouts/${segment(route.checkoutId)}`;
      return "/workspace";
    case "plans": {
      const plan = route.planId ? `/plans/${segment(route.planId)}` : "/plans";
      return route.tab === "edit" ? `${plan}/tickets` : plan;
    }
    case "tickets":
      if (route.ticket) return `/tickets/${segment(route.ticket)}`;
      return route.tab === "search" ? "/tickets/search" : "/tickets";
    case "pullRequests":
      return route.checkoutId
        ? `/pull-requests/${segment(route.checkoutId)}`
        : "/pull-requests";
    case "checkouts":
      if (route.checkoutId) return `/checkouts/${segment(route.checkoutId)}`;
      return route.tab === "checkouts"
        ? "/checkouts"
        : `/checkouts/${route.tab}`;
    case "settings":
      return route.tab === DEFAULT_SETTINGS_TAB
        ? "/settings"
        : `/settings/${SETTINGS_SEGMENTS[route.tab] ?? route.tab}`;
    default:
      return VIEW_PATHS[route.view];
  }
}

// A document's path: /documents/<id>, then /full for the full-page editor and
// /versions/<id> for an earlier version, e.g. /documents/<id>/full/versions/<id>.
export type DocumentLocation = {
  documentId?: string;
  full?: boolean;
  versionId?: string;
};

export function parseDocumentPath(path: string): DocumentLocation | null {
  const parts = path.split("/").filter(Boolean).map(decodeSegment);
  if (parts[0] !== "documents") return null;
  const [, documentId, ...rest] = parts;
  const full = rest[0] === "full";
  if (full) rest.shift();
  return {
    documentId,
    full,
    versionId: rest[0] === "versions" ? rest[1] : undefined,
  };
}

export function documentPath({
  documentId,
  full,
  versionId,
}: DocumentLocation) {
  if (!documentId) return "/documents";
  return [
    `/documents/${segment(documentId)}`,
    full ? "/full" : "",
    versionId ? `/versions/${segment(versionId)}` : "",
  ].join("");
}

// An open session's path: /sessions/harness/<id> or /sessions/shell/<id>.
// /sessions/agent/<id> is the harness path's earlier name.
export type SessionLocation = { kind: "agent" | "shell"; sessionId: string };

export function parseSessionPath(path: string): SessionLocation | null {
  const [first, kind, id] = path.split("/").filter(Boolean).map(decodeSegment);
  if (first !== "sessions" || !id) return null;
  if (kind === "harness" || kind === "agent")
    return { kind: "agent", sessionId: id };
  return kind === "shell" ? { kind, sessionId: id } : null;
}

export const sessionPath = ({ kind, sessionId }: SessionLocation) =>
  `/sessions/${kind === "agent" ? "harness" : kind}/${segment(sessionId)}`;

// Asks the page to show a short notice, e.g. that a linked session has ended.
export const SHOW_NOTICE = "minions:show-notice";
export const showNotice = (message: string) =>
  window.dispatchEvent(
    new CustomEvent<string>(SHOW_NOTICE, { detail: message }),
  );

// A tracked ticket's row in the Tickets table.
export const ticketRowPath = (identifier: string) =>
  routePath({ view: "tickets", tab: "tracked", ticket: identifier });

// A checkout's row in the Pull Requests table.
export const pullRequestRowPath = (checkoutId: string) =>
  routePath({ view: "pullRequests", checkoutId });

export const checkoutRowPath = (checkoutId: string) =>
  routePath({ view: "checkouts", tab: "checkouts", checkoutId });

// Reads a path; unknown paths open Documents.
export function parseRoute(
  path: string,
  settingsTabs: readonly string[],
): Route {
  const parts = path.split("/").filter(Boolean).map(decodeSegment);
  const [first, second, third] = parts;
  switch (first) {
    case "plans": {
      // /plans/tickets edits the first plan; /plans/<id>/tickets edits that one.
      const planId = second && second !== "tickets" ? second : undefined;
      const edit = (planId ? third : second) === "tickets";
      return {
        view: "plans",
        ...(edit ? { tab: "edit" as const } : {}),
        ...(planId ? { planId } : {}),
      };
    }
    case "workspace":
      if (second === "tickets" && third) return { view: "work", ticket: third };
      if (second === "checkouts" && third)
        return { view: "work", checkoutId: third };
      return { view: "work" };
    case "tickets":
      if (second === "search") return { view: "tickets", tab: "search" };
      if (second) return { view: "tickets", tab: "tracked", ticket: second };
      return { view: "tickets", tab: "tracked" };
    case "checkouts":
      if (second === "removed") return { view: "checkouts", tab: second };
      if (second)
        return { view: "checkouts", tab: "checkouts", checkoutId: second };
      return { view: "checkouts", tab: "checkouts" };
    case "pull-requests":
      return second
        ? { view: "pullRequests", checkoutId: second }
        : { view: "pullRequests" };
    case "sessions":
      return { view: "tmux" };
    case "settings": {
      const tab = second ? (SETTINGS_IDS[second] ?? second) : undefined;
      return {
        view: "settings",
        tab: tab && settingsTabs.includes(tab) ? tab : DEFAULT_SETTINGS_TAB,
      };
    }
    case "guide":
      return { view: "guide" };
    default:
      return { view: "documents" };
  }
}

// Links from before paths: #workspace, #workspace?ticket=X,
// #workspace-directory-<id> and #directories-directory-<id>.
export function legacyHashPath(hash: string): string | null {
  if (!hash.startsWith("#")) return null;
  const checkout = hash.match(/^#(workspace|directories)-directory-(.+)$/);
  if (checkout)
    return checkout[1] === "workspace"
      ? `/workspace/checkouts/${segment(checkout[2])}`
      : `/checkouts/${segment(checkout[2])}`;
  if (hash.startsWith("#workspace")) {
    const ticket = hash.match(/[?&]ticket=([^&]+)/)?.[1];
    return ticket
      ? `/workspace/tickets/${segment(decodeURIComponent(ticket))}`
      : "/workspace";
  }
  return null;
}

// Paths from before Directories were renamed Checkouts, and before root
// directories moved to Settings, as their current paths; null when current.
export function legacyPath(path: string): string | null {
  const parts = path.split("/").filter(Boolean);
  const [first, second, ...rest] = parts;
  if (first === "directories")
    return second === "roots"
      ? "/settings/directories"
      : ["/checkouts", ...parts.slice(1)].join("/");
  if (first === "workspace" && second === "directories")
    return ["/workspace/checkouts", ...rest].join("/");
  if (first === "settings" && second === "root-directories")
    return "/settings/directories";
  return null;
}

// On load, rewrites a #… link from before paths, and "/", to its path.
export function redirectLegacyLocation() {
  const legacy =
    legacyHashPath(window.location.hash) ??
    legacyPath(window.location.pathname);
  const path =
    legacy ?? (window.location.pathname === "/" ? "/documents" : null);
  if (path || window.location.hash || window.location.search)
    window.history.replaceState(null, "", path ?? window.location.pathname);
  snapshot = { path: window.location.pathname, visit };
}

// The current path, shared by every component and updated on Back and Forward.
const listeners = new Set<() => void>();
const notify = () => listeners.forEach((listener) => listener());
// Counts navigations, so following a link to the page already shown still
// re-applies it (scrolls to the row again, re-filters).
let visit = 0;
// Outside a browser, as in unit tests, the path starts at "/".
let snapshot = {
  path: typeof window === "undefined" ? "/" : window.location.pathname,
  visit,
};

function subscribe(listener: () => void) {
  if (listeners.size === 0) window.addEventListener("popstate", onPopState);
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
    if (listeners.size === 0)
      window.removeEventListener("popstate", onPopState);
  };
}

function onPopState() {
  snapshot = { path: window.location.pathname, visit: ++visit };
  notify();
}

export function useLocationPath() {
  return useSyncExternalStore(subscribe, () => snapshot);
}

export function navigate(path: string, { replace = false } = {}) {
  if (
    path !== window.location.pathname ||
    window.location.search ||
    window.location.hash
  )
    window.history[replace ? "replaceState" : "pushState"](null, "", path);
  snapshot = { path, visit: ++visit };
  notify();
}

// A click the browser should handle itself, such as opening a new tab.
export const modifiedClick = (event: React.MouseEvent) =>
  event.button !== 0 ||
  event.metaKey ||
  event.ctrlKey ||
  event.shiftKey ||
  event.altKey;

// Follows an in-app link without reloading; modified clicks keep the
// browser's default, such as opening a new tab.
export function followLink(
  event: React.MouseEvent<HTMLAnchorElement>,
  path = event.currentTarget.pathname,
) {
  if (modifiedClick(event)) return;
  event.preventDefault();
  navigate(path);
}
