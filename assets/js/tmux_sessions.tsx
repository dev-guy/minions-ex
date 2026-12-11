import { useSessionSnapshot, workspaceSessionsKey } from "./workspace_sessions";
import { agentSessionName } from "./workspace_session_switcher";
import { harnessLabel, useHarnesses } from "./harnesses";
import React, { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import {
  keepPreviousData,
  useQuery,
  useQueryClient,
} from "@tanstack/react-query";
import { rpc, headers, unwrap } from "./api";
import { TableScroll } from "./table_scroll";
import { JumpToFilters } from "./jump_to_filters";
import { FilterCountChip } from "./filter_count_chip";
import { useOpenSession } from "./terminal_history_menu";
import { BranchName } from "./branch_name";
import { IconLabeled } from "./link_icons";
import { StopSessionDialog } from "./stop_session_dialog";
import { useTerminalPreview } from "./terminal_preview";
import { CheckoutPath } from "./checkout_path";
import { CheckoutCommentCell } from "./rich_comment";
import { ElapsedTime } from "./elapsed_time";
import { formatDateTime } from "./dates";
import { WorkspaceChoiceFilter, WorkspaceSearchFilter } from "./choice_filter";
import { TicketLink, type TicketLinkTicket } from "./ticket_link";
import { PullRequestLink } from "./pull_request_link";
import {
  ResumeCheckoutConversation,
  type Conversation,
} from "./resume_conversation";
import {
  compareColumns,
  ticketSortKey,
  toggleCheckoutSort,
  type ColumnSort,
} from "./checkout_sort";

type TmuxSession = {
  key: string;
  // Signs a stop; null on a closed session, which has nothing to stop.
  token: string | null;
  name: string;
  socket: string;
  user: string;
  os_user: string;
  mine: boolean;
  checkout: string;
  command: string;
  status: string;
  attached: boolean;
  panes: number;
  // When tmux last saw activity in the session, as ISO 8601.
  last_activity_at: string | null;
  app_session: {
    session_id: string;
    kind: "agent" | "shell";
    // The harness key of an agent session.
    agent: string | null;
    checkout_id: string;
    name: string | null;
  } | null;
  // The conversation to resume, when this is a harness session that has ended.
  conversation: (Conversation & { checkout_id: string }) | null;
};
type SessionSortKey =
  | "user"
  | "checkout"
  | "ticket"
  | "pullRequest"
  | "branch"
  | "terminal"
  | "session"
  | "socket"
  | "status"
  | "command"
  | "lastUsed"
  | "checkoutLastUsed";
const checkoutFilterKey = "minions.tmux-sessions-filter.checkout";
const nameFilterKey = "minions.tmux-sessions-filter.name";
const ticketFilterKey = "minions.tmux-sessions-filter.ticket";
const ticketTextFilterKey = "minions.tmux-sessions-filter.ticket-text";
const pullRequestFilterKey = "minions.tmux-sessions-filter.pull-request";
const scopeFilterKey = "minions.tmux-sessions-filter.scope";
const statusFilterKey = "minions.tmux-sessions-filter.status";

// A text filter remembered in this browser.
function useStoredFilter(key: string) {
  const [value, setValue] = useState(() => {
    try {
      return localStorage.getItem(key) || "";
    } catch {
      return "";
    }
  });
  const change = (next: string) => {
    setValue(next);
    try {
      if (next) localStorage.setItem(key, next);
      else localStorage.removeItem(key);
    } catch {
      /* Filtering still works when browser storage is unavailable. */
    }
  };
  return [value, change] as const;
}
const sessionColumns: [SessionSortKey, string][] = [
  ["checkout", "Checkout"],
  ["terminal", "Name"],
  ["ticket", "Ticket"],
  ["pullRequest", "Pull request"],
  ["branch", "Branch"],
  ["status", "Status"],
  ["command", "Command"],
  ["lastUsed", "Last used"],
  ["checkoutLastUsed", "Checkout last used"],
  ["session", "tmux session"],
  ["socket", "tmux socket"],
  ["user", "User"],
];
// A time with how long ago it was beneath; a dash when there is none.
function LastUsed({ at }: { at: string | null | undefined }) {
  if (!at) return <span className="muted">—</span>;
  return (
    <div className="stack-tight">
      <time dateTime={at}>{formatDateTime(at)}</time>
      <small className="muted">
        <ElapsedTime since={Date.parse(at)} />
      </small>
    </div>
  );
}
// Asks for a closed session's run settings, then resumes it in a new terminal.
function ResumeSessionDialog({
  conversation,
  onClose,
}: {
  conversation: NonNullable<TmuxSession["conversation"]>;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => dialog?.close();
  }, []);
  return createPortal(
    <div className="app-shell stop-session-dialog-host">
      <dialog
        ref={ref}
        id="resume-tmux-session-dialog"
        aria-labelledby="resume-tmux-session-dialog-title"
        onKeyDown={(event) => {
          if (event.key === "Escape") event.stopPropagation();
        }}
        onCancel={(event) => {
          event.preventDefault();
          onClose();
        }}
      >
        <h2 id="resume-tmux-session-dialog-title">Resume session</h2>
        <ResumeCheckoutConversation
          id="tmux-session"
          conversation={conversation}
          cancel={onClose}
          done={onClose}
        />
      </dialog>
    </div>,
    document.body,
  );
}
function ActionIcon({ name, busy = false }: { name: "stop"; busy?: boolean }) {
  return (
    <svg
      width="18"
      height="18"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={busy ? "animate-spin" : undefined}
    >
      <path
        d={
          busy
            ? "M20 7v5h-5M4 17v-5h5M6 6a8 8 0 0 1 14 6M4 12a8 8 0 0 0 14 6"
            : {
                stop: "M12 3v9M18.36 6.64a9 9 0 1 1-12.73 0",
              }[name]
        }
      />
    </svg>
  );
}
async function action(operation: string, params: Record<string, unknown> = {}) {
  return unwrap(
    rpc.agentAction({ headers: headers(), input: { operation, params } }),
  );
}
export function TmuxSessions() {
  const harnesses = useHarnesses().data;
  const cache = useQueryClient();
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState("");
  const [cleanupResult, setCleanupResult] = useState<number | null>(null);
  // Blank shows every user's sessions.
  const [scopeFilter, changeScopeFilter] = useStoredFilter(scopeFilterKey);
  const scope = scopeFilter === "mine" ? "mine" : "all";
  const [checkoutFilter, changeCheckoutFilter] =
    useStoredFilter(checkoutFilterKey);
  const [nameFilter, changeNameFilter] = useStoredFilter(nameFilterKey);
  const [ticketFilter, changeTicketFilter] = useStoredFilter(ticketFilterKey);
  const [ticketTextFilter, changeTicketTextFilter] =
    useStoredFilter(ticketTextFilterKey);
  const [pullRequestFilter, changePullRequestFilter] =
    useStoredFilter(pullRequestFilterKey);
  const [statusFilter, changeStatusFilter] = useStoredFilter(statusFilterKey);
  const openSession = useOpenSession();
  const snapshot = useSessionSnapshot();
  const terminalPreview = useTerminalPreview();
  // The name shown on the session's tab in Minions.
  const terminalName = (app: NonNullable<TmuxSession["app_session"]>) => {
    if (app.kind === "shell")
      return (
        snapshot.data?.terminals.find((t) => t.session_id === app.session_id)
          ?.name || app.name
      );
    const run = snapshot.data?.runs.find(
      (r) => r.session_id === app.session_id,
    );
    return run?.name || app.name || (run && agentSessionName(run, harnesses));
  };
  const query = useQuery({
    queryKey: ["tmux-sessions"],
    queryFn: async () =>
      (await action("list_tmux_sessions")) as {
        sessions: TmuxSession[];
        unavailable_servers: { socket: string; user: string; error: string }[];
      },
    refetchOnWindowFocus: "always",
    refetchIntervalInBackground: false,
    refetchInterval: (query) =>
      query.state.data?.sessions.some((session) => session.status === "Running")
        ? 5_000
        : 60_000,
  });
  // Closed sessions load a page at a time, only while the Closed filter is on.
  // The server applies the filters so a later match still fills the page: it
  // gets the workspace checkouts matching the checkout, pull request and ticket
  // filters, since those come from this page's dashboard. Each page's cursor is
  // kept so Previous can go back; changing a filter starts over.
  const showingClosed = statusFilter === "Closed";
  const closedFilters = (() => {
    const lower = (text: string) => text.trim().toLowerCase();
    const checkout = lower(checkoutFilter);
    const pullRequest = pullRequestFilter.trim().replace(/^#/, "");
    const ticket = lower(ticketFilter);
    const ticketText = lower(ticketTextFilter);
    const checkouts = openSession?.dashboard.checkouts ?? [];
    return {
      checkout_ids:
        checkout || pullRequest
          ? checkouts
              .filter(
                (dir) =>
                  (!checkout ||
                    [dir.path, dir.title || ""].some((name) =>
                      name.toLowerCase().includes(checkout),
                    )) &&
                  (!pullRequest ||
                    String(
                      openSession?.pullRequest(dir.id)?.number ?? "",
                    ).includes(pullRequest)),
              )
              .map((dir) => dir.id)
          : undefined,
      name: lower(nameFilter) || undefined,
      ticket: ticket || undefined,
      ticket_text: ticketText || undefined,
      ticket_checkout_ids:
        ticket || ticketText
          ? checkouts
              .filter((dir) => {
                const found = openSession?.ticket(dir.id);
                return (
                  !!found &&
                  found.identifier.toLowerCase().includes(ticket) &&
                  (!ticketText ||
                    [found.title, found.description].some((text) =>
                      text?.toLowerCase().includes(ticketText),
                    ))
                );
              })
              .map((dir) => dir.id)
          : undefined,
    };
  })();
  const closedKey = JSON.stringify(closedFilters);
  const [closedPaging, setClosedPaging] = useState({
    key: closedKey,
    cursors: [0],
  });
  const closedCursors =
    closedPaging.key === closedKey ? closedPaging.cursors : [0];
  const setClosedCursors = (cursors: number[]) =>
    setClosedPaging({ key: closedKey, cursors });
  const closedPage = closedCursors.length - 1;
  const closedQuery = useQuery({
    queryKey: ["tmux-sessions", "closed", closedKey, closedCursors[closedPage]],
    queryFn: async () =>
      (await action("closed_sessions", {
        ...closedFilters,
        cursor: closedCursors[closedPage],
      })) as { sessions: TmuxSession[]; next_cursor: number | null },
    enabled: showingClosed,
    placeholderData: keepPreviousData,
  });
  const changeStatus = (next: string) => {
    setClosedCursors([0]);
    changeStatusFilter(next);
  };
  const shown = showingClosed ? closedQuery : query;
  const [sorts, setSorts] = useState<ColumnSort<SessionSortKey>[]>([]);
  // The workspace checkouts a session runs in, matched by path, falling back
  // to the checkout Minions started it in.
  const sessionCheckouts = (session: TmuxSession) => {
    const byPath = (session.checkout ? session.checkout.split(", ") : [])
      .map((path) => openSession?.checkoutAt(path))
      .filter((dir) => !!dir);
    const started =
      session.app_session &&
      openSession?.checkout(session.app_session.checkout_id);
    return byPath.length ? byPath : started ? [started] : [];
  };
  // An agent's own ticket, else the tickets reserving the session's checkouts.
  const sessionTickets = (
    session: TmuxSession,
  ): (TicketLinkTicket & { description?: string | null })[] => {
    const app = session.app_session;
    const run =
      app?.kind === "agent"
        ? snapshot.data?.runs.find((r) => r.session_id === app.session_id)
        : undefined;
    // A closed session's own ticket comes with its conversation.
    const own = run?.ticket || session.conversation?.ticket;
    // The snapshot's ticket has no description; the dashboard's copy does.
    if (own) return [openSession?.ticketByIdentifier(own.identifier) || own];
    const tickets = sessionCheckouts(session)
      .map((dir) => openSession?.ticket(dir.id))
      .filter((ticket) => !!ticket);
    return tickets.filter(
      (ticket, index) =>
        tickets.findIndex((t) => t.identifier === ticket.identifier) === index,
    );
  };
  // The pull requests of the session's workspace checkouts, one per URL.
  const sessionPullRequests = (session: TmuxSession) => {
    const prs = sessionCheckouts(session)
      .map((dir) => openSession?.pullRequest(dir.id))
      .filter((pr) => !!pr);
    return prs.filter(
      (pr, index) => prs.findIndex((p) => p.url === pr.url) === index,
    );
  };
  // The latest time Minions recorded a terminal opened or typed into in any of
  // the session's workspace checkouts.
  const checkoutLastUsed = (session: TmuxSession) =>
    sessionCheckouts(session)
      .map((dir) => dir.lastTerminalUsedAt)
      .filter((at): at is string => !!at)
      .sort()
      .at(-1) ?? null;
  const sortValues = (session: TmuxSession) => ({
    user: session.user,
    checkout: session.checkout || null,
    ticket: sessionTickets(session)[0]
      ? ticketSortKey(sessionTickets(session)[0])
      : null,
    pullRequest: sessionPullRequests(session)[0]?.number ?? null,
    branch:
      sessionCheckouts(session)
        .map((dir) => dir.branch)
        .filter(Boolean)
        .join(", ") || null,
    terminal:
      (session.app_session && terminalName(session.app_session)) || null,
    session: session.name,
    socket: session.socket,
    status: session.status,
    command: session.command || null,
    lastUsed: session.last_activity_at
      ? Date.parse(session.last_activity_at)
      : null,
    checkoutLastUsed: checkoutLastUsed(session)
      ? Date.parse(checkoutLastUsed(session)!)
      : null,
  });
  const checkoutNeedle = checkoutFilter.trim().toLowerCase();
  // Matches a session's checkout paths or the titles of its workspace checkouts.
  const matchesCheckout = (session: TmuxSession) =>
    !checkoutNeedle ||
    [
      ...(session.checkout ? session.checkout.split(", ") : []),
      ...sessionCheckouts(session).map((dir) => dir.title || ""),
    ].some((name) => name.toLowerCase().includes(checkoutNeedle));
  const nameNeedle = nameFilter.trim().toLowerCase();
  // Matches the tmux session name or the name of its Minions terminal tab.
  const matchesName = (session: TmuxSession) =>
    !nameNeedle ||
    [
      session.name,
      session.app_session ? terminalName(session.app_session) : undefined,
    ].some((name) => name?.toLowerCase().includes(nameNeedle));
  const ticketNeedle = ticketFilter.trim().toLowerCase();
  const matchesTicket = (session: TmuxSession) =>
    !ticketNeedle ||
    sessionTickets(session).some((ticket) =>
      ticket.identifier.toLowerCase().includes(ticketNeedle),
    );
  const ticketTextNeedle = ticketTextFilter.trim().toLowerCase();
  const matchesTicketText = (session: TmuxSession) =>
    !ticketTextNeedle ||
    sessionTickets(session).some((ticket) =>
      [ticket.title, ticket.description].some((text) =>
        text?.toLowerCase().includes(ticketTextNeedle),
      ),
    );
  const pullRequestNeedle = pullRequestFilter.trim().replace(/^#/, "");
  const matchesPullRequest = (session: TmuxSession) =>
    !pullRequestNeedle ||
    sessionPullRequests(session).some(
      (pr) =>
        pr.number != null && String(pr.number).includes(pullRequestNeedle),
    );
  const matchesStatus = (session: TmuxSession) =>
    !statusFilter || session.status === statusFilter;
  const filtering =
    scope === "mine" ||
    !!checkoutNeedle ||
    !!nameNeedle ||
    !!ticketNeedle ||
    !!ticketTextNeedle ||
    !!pullRequestNeedle ||
    !!statusFilter;
  const scopedSessions = (shown.data?.sessions || []).filter(
    (session) => scope === "all" || session.mine,
  );
  const sessions = scopedSessions
    .filter(matchesCheckout)
    .filter(matchesName)
    .filter(matchesTicket)
    .filter(matchesTicketText)
    .filter(matchesPullRequest)
    .filter(matchesStatus)
    .map((session) => ({ session, values: sortValues(session) }))
    .sort(
      (a, b) =>
        compareColumns(a.values, b.values, sorts) ||
        a.session.key.localeCompare(b.session.key),
    )
    .map(({ session }) => session);
  const sortHeader = (key: SessionSortKey, label: string) => {
    const index = sorts.findIndex((sort) => sort.key === key);
    const sort = sorts[index];
    return (
      <th
        key={key}
        aria-sort={
          sort
            ? index === 0
              ? sort.descending
                ? "descending"
                : "ascending"
              : "other"
            : "none"
        }
      >
        <button
          id={`sort-tmux-sessions-${key}`}
          className="quiet small"
          title="Click to sort. Shift-click to add or change a secondary sort."
          aria-label={`Sort by ${label}${sort ? `, ${sort.descending ? "descending" : "ascending"}, order ${index + 1}` : ""}`}
          onClick={(event) =>
            setSorts((current) =>
              toggleCheckoutSort(current, key, event.shiftKey),
            )
          }
        >
          {label}
          {sort && (
            <span className="sort-precedence">
              {sort.descending ? "↓" : "↑"}
              {index + 1}
            </span>
          )}
        </button>
      </th>
    );
  };
  async function refreshSessionViews() {
    await Promise.all([
      cache.invalidateQueries({ queryKey: ["tmux-sessions"] }),
      cache.invalidateQueries({ queryKey: workspaceSessionsKey }),
      cache.invalidateQueries({ queryKey: ["dashboard"] }),
    ]);
  }
  async function closeStaleSessions() {
    setBusy("cleanup");
    setError("");
    setCleanupResult(null);
    try {
      const { closed } = (await action("close_stale_sessions")) as {
        closed: number;
      };
      await refreshSessionViews();
      setCleanupResult(closed);
    } catch (error) {
      setError((error as Error).message);
    } finally {
      setBusy(null);
    }
  }

  const [stopping, setStopping] = useState<TmuxSession | null>(null);
  const [resuming, setResuming] = useState<TmuxSession["conversation"]>(null);
  async function stop(session: TmuxSession) {
    setBusy(session.key);
    setError("");
    try {
      await action("stop_tmux_session", { token: session.token });
      await refreshSessionViews();
    } catch (error) {
      setError((error as Error).message);
    } finally {
      setBusy(null);
    }
  }
  const total = shown.data?.sessions.length ?? 0;
  return (
    <section className="panel">
      <div
        id="tmux-session-filters"
        className="workspace-filters tmux-session-filters"
        role="group"
        aria-label="Session filters"
      >
        <div className="workspace-filters-heading">
          <h2 id="tmux-session-count">
            <span className="muted row-count">
              {filtering ? `${sessions.length} of ${total}` : sessions.length}{" "}
              {(filtering ? total : sessions.length) === 1
                ? "session"
                : "sessions"}
            </span>{" "}
            <button
              id="tmux-sessions-help"
              type="button"
              className="table-icon-button table-icon-button-small help-tip"
              aria-label="About sessions"
              data-tooltip="Machine-wide tmux sessions across all users, Set Status to Closed to page through your ended harness sessions that can resume. Protected servers are listed separately when OS permissions prevent access. Click a row to open running sessions."
            >
              <span
                className="hero-question-mark-circle size-3.5"
                aria-hidden="true"
              />
            </button>
          </h2>
          <FilterCountChip
            id="clear-tmux-session-filters"
            count={
              [
                scope === "mine",
                checkoutNeedle,
                nameNeedle,
                ticketNeedle,
                ticketTextNeedle,
                pullRequestNeedle,
                statusFilter,
              ].filter(Boolean).length
            }
            clearLabel="Clear filters"
            onClear={() => {
              changeScopeFilter("");
              changeCheckoutFilter("");
              changeNameFilter("");
              changeTicketFilter("");
              changeTicketTextFilter("");
              changePullRequestFilter("");
              changeStatus("");
            }}
          />
        </div>
        <div className="workspace-filter-fields">
          <div className="workspace-filter-row">
            <div className="workspace-filter-field tmux-session-scope-field">
              <label
                className="workspace-filter-label"
                htmlFor="tmux-session-scope"
              >
                Show
              </label>
              <div className="workspace-filter-control">
                <select
                  id="tmux-session-scope"
                  value={scope}
                  onChange={(event) =>
                    changeScopeFilter(
                      event.target.value === "mine" ? "mine" : "",
                    )
                  }
                >
                  <option value="all">All sessions</option>
                  <option value="mine">Only my sessions</option>
                </select>
              </div>
            </div>
            <WorkspaceSearchFilter
              idPrefix="tmux-session"
              field="checkout"
              label="Checkout"
              value={checkoutFilter}
              onChange={changeCheckoutFilter}
            />
            <WorkspaceSearchFilter
              idPrefix="tmux-session"
              field="name"
              label="Session name"
              value={nameFilter}
              onChange={changeNameFilter}
            />
            <WorkspaceSearchFilter
              idPrefix="tmux-session"
              field="ticket"
              label="Ticket ID"
              value={ticketFilter}
              onChange={changeTicketFilter}
            />
            <WorkspaceSearchFilter
              idPrefix="tmux-session"
              field="ticket-text"
              label="Ticket title or description"
              value={ticketTextFilter}
              onChange={changeTicketTextFilter}
            />
            <WorkspaceSearchFilter
              idPrefix="tmux-session"
              field="pull-request"
              label="Pull request #"
              value={pullRequestFilter}
              onChange={changePullRequestFilter}
            />
            <WorkspaceChoiceFilter
              idPrefix="tmux-session"
              field="status"
              label="Status"
              value={statusFilter}
              onChange={changeStatus}
              options={[
                {
                  value: "Running",
                  label: "Running",
                  title: "At least one pane still has a live process",
                },
                {
                  value: "Stopped",
                  label: "Stopped",
                  title:
                    "tmux still has the session, but every pane's process has exited",
                },
                {
                  value: "Closed",
                  label: "Closed",
                  title:
                    "tmux no longer has the session. Lists your ended harness sessions that can resume, a page at a time",
                },
              ]}
            />
          </div>
        </div>
      </div>
      <JumpToFilters id="tmux-sessions-jump-to-filters" />
      {(error || shown.isError) && (
        <p role="alert" className="error">
          {error || shown.error?.message}
        </p>
      )}
      {scope === "all" && !!query.data?.unavailable_servers?.length && (
        <div className="notice" role="status">
          <strong>Some users’ terminal servers could not be read</strong>
          <ul>
            {query.data.unavailable_servers.map((server) => (
              <li key={server.socket}>
                {server.user} · {server.socket}: {server.error}
              </li>
            ))}
          </ul>
        </div>
      )}
      {shown.isPending ? (
        <p role="status">
          {showingClosed
            ? "Loading closed sessions…"
            : "Loading terminal sessions…"}
        </p>
      ) : sessions.length ? (
        <>
          <TableScroll>
            <table id="tmux-sessions-table">
              <thead>
                <tr className="table-reset-sorting-row">
                  <th colSpan={sessionColumns.length + 2}>
                    {sorts.length > 0 && (
                      <button
                        id="reset-tmux-session-sorting"
                        type="button"
                        className="secondary small"
                        onClick={() => setSorts([])}
                      >
                        Reset sorting
                      </button>
                    )}
                    <small>
                      Shift-click a column heading to sort by multiple columns.
                      Numbers show sort precedence.
                    </small>
                  </th>
                </tr>
                <tr>
                  <th className="tmux-session-actions">Actions</th>
                  {sessionColumns.map(([key, label]) => (
                    <React.Fragment key={key}>
                      {sortHeader(key, label)}
                      {key === "terminal" && <th>Checkout notes</th>}
                    </React.Fragment>
                  ))}
                </tr>
              </thead>
              <tbody>
                {sessions.map((session) => {
                  const app = session.app_session;
                  const dir = app && openSession?.checkout(app.checkout_id);
                  const reason = !app
                    ? "Not started by the application, so it can't be opened here"
                    : !dir
                      ? "This session's checkout is not in the workspace"
                      : session.status !== "Running"
                        ? "This session has ended"
                        : "";
                  // Only the viewer's own running sessions can be previewed.
                  const previewReason = !app
                    ? "Not started by the application, so it can't be previewed"
                    : !session.mine
                      ? "Only your own sessions can be previewed"
                      : session.status !== "Running"
                        ? "This session has ended"
                        : "";
                  const open = () =>
                    !reason &&
                    app &&
                    dir &&
                    openSession?.open({
                      sessionId: app.session_id,
                      kind: app.kind,
                      checkoutId: dir.id,
                      checkoutName:
                        dir.title ||
                        dir.path.split("/").filter(Boolean).at(-1) ||
                        dir.path,
                      path: dir.path,
                      name:
                        app.name ||
                        (app.kind === "agent" && app.agent
                          ? harnessLabel(harnesses, app.agent)
                          : session.name),
                      visitedAt: Date.now(),
                    });
                  const previewTarget = app && {
                    kind: app.kind,
                    sessionId: app.session_id,
                    open: reason ? undefined : open,
                    comment: dir && openSession?.comment(dir.id),
                  };
                  return (
                    <tr
                      key={session.key}
                      className={reason ? undefined : "tmux-session-openable"}
                      // Open rows rely on the pointer and highlight; a row-wide
                      // tooltip would stack on the cells' own tooltips.
                      title={reason || undefined}
                      // Clicks on the row's own controls and links do their own thing.
                      onClick={(event) =>
                        !(event.target as Element).closest(
                          "button, a, input",
                        ) && open()
                      }
                    >
                      <td className="tmux-session-actions">
                        <button
                          id={`preview-tmux-session-${session.key}`}
                          type="button"
                          className="table-icon-button terminal-history-peek"
                          aria-label="Preview session"
                          aria-disabled={!!previewReason || undefined}
                          aria-pressed={
                            app
                              ? terminalPreview.showing ===
                                `${app.kind}:${app.session_id}`
                              : false
                          }
                          data-tooltip={previewReason || "Preview"}
                          {...(!previewReason &&
                            previewTarget &&
                            terminalPreview.hoverProps(previewTarget))}
                          onClick={(event) =>
                            !previewReason &&
                            previewTarget &&
                            terminalPreview.toggle(
                              previewTarget,
                              event.currentTarget,
                            )
                          }
                        >
                          <span
                            className="hero-eye size-4"
                            aria-hidden="true"
                          />
                        </button>
                        {session.conversation && (
                          <button
                            id={`resume-tmux-session-${session.key}`}
                            type="button"
                            className="table-icon-button"
                            aria-label="Resume session"
                            data-tooltip="Resume session"
                            disabled={busy !== null}
                            onClick={() => setResuming(session.conversation)}
                          >
                            <span
                              className="hero-play size-4"
                              aria-hidden="true"
                            />
                          </button>
                        )}
                        {session.token && (
                          <button
                            id={`stop-tmux-session-${session.key}`}
                            type="button"
                            className="table-icon-button table-icon-button-danger"
                            aria-label={
                              busy === session.key
                                ? "Stopping session"
                                : "Stop session"
                            }
                            data-tooltip={
                              busy === session.key
                                ? "Stopping…"
                                : "Stop session"
                            }
                            aria-busy={busy === session.key}
                            disabled={busy !== null}
                            onClick={() => setStopping(session)}
                          >
                            <ActionIcon
                              name="stop"
                              busy={busy === session.key}
                            />
                          </button>
                        )}
                      </td>
                      <td>
                        {session.checkout
                          ? session.checkout
                              .split(", ")
                              .map((path) => (
                                <CheckoutPath
                                  key={path}
                                  path={path}
                                  maxNameLength={25}
                                  title={
                                    (session.app_session &&
                                      openSession?.checkout(
                                        session.app_session.checkout_id,
                                      )?.title) ||
                                    undefined
                                  }
                                />
                              ))
                          : "Unknown"}
                      </td>
                      <td>
                        {(session.app_session &&
                          terminalName(session.app_session)) || (
                          <span className="muted">
                            {session.app_session
                              ? "Unnamed"
                              : "Not from the application"}
                          </span>
                        )}
                      </td>
                      <td>
                        {dir ? (
                          <CheckoutCommentCell
                            id={`tmux-session-comment-${session.key}`}
                            checkoutId={dir.id}
                            comment={dir.comment}
                            wrap
                          />
                        ) : (
                          <span className="muted">—</span>
                        )}
                      </td>
                      <td>
                        {sessionTickets(session).length ? (
                          <div className="stack-tight">
                            {sessionTickets(session).map((ticket) => (
                              <TicketLink
                                key={ticket.identifier}
                                ticket={ticket}
                                icon
                              />
                            ))}
                          </div>
                        ) : (
                          <span className="muted">—</span>
                        )}
                      </td>
                      <td>
                        {sessionPullRequests(session).length ? (
                          <div className="stack-tight">
                            {sessionPullRequests(session).map((pr) => (
                              <PullRequestLink
                                key={pr.url}
                                href={pr.url}
                                title={pr.title}
                                icon
                              >
                                #{pr.number}
                              </PullRequestLink>
                            ))}
                          </div>
                        ) : (
                          <span className="muted">—</span>
                        )}
                      </td>
                      <td className="tmux-session-branch">
                        {sessionCheckouts(session).length ? (
                          <div className="stack-tight">
                            {sessionCheckouts(session).map(
                              (dir) =>
                                dir.repositoryId && (
                                  <IconLabeled kind="branch" key={dir.id}>
                                    <BranchName
                                      branch={dir.branch}
                                      repositoryId={dir.repositoryId}
                                      checkoutId={dir.id}
                                    />
                                  </IconLabeled>
                                ),
                            )}
                          </div>
                        ) : (
                          <span className="muted">Unknown</span>
                        )}
                      </td>
                      <td>
                        {session.status}
                        {session.status !== "Closed" && (
                          <small>
                            {session.attached ? "Attached" : "Detached"} ·{" "}
                            {session.panes} pane(s)
                          </small>
                        )}
                      </td>
                      <td>{session.command}</td>
                      <td>
                        <LastUsed at={session.last_activity_at} />
                      </td>
                      <td>
                        <LastUsed at={checkoutLastUsed(session)} />
                      </td>
                      <td className="tmux-session-name">
                        <code>{session.name}</code>
                      </td>
                      <td className="tmux-session-socket">
                        <code>{session.socket}</code>
                      </td>
                      <td>
                        {session.user}
                        <small>OS user: {session.os_user}</small>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </TableScroll>
        </>
      ) : (
        !shown.isError && (
          <p className="empty">
            {filtering && scopedSessions.length
              ? "No sessions match the filters."
              : showingClosed
                ? "You have no closed sessions to resume."
                : scope === "mine"
                  ? "You have no readable terminal sessions."
                  : "No readable terminal sessions found."}
          </p>
        )
      )}
      {showingClosed &&
        (closedPage > 0 || closedQuery.data?.next_cursor != null) && (
          <div
            id="tmux-sessions-closed-pagination"
            className="actions checkout-conversations-pagination"
          >
            <button
              id="tmux-sessions-closed-previous"
              type="button"
              className="secondary small"
              disabled={!closedPage || closedQuery.isFetching}
              onClick={() => setClosedCursors(closedCursors.slice(0, -1))}
            >
              Previous
            </button>
            <span>Page {closedPage + 1}</span>
            <button
              id="tmux-sessions-closed-next"
              type="button"
              className="secondary small"
              disabled={
                closedQuery.data?.next_cursor == null || closedQuery.isFetching
              }
              onClick={() =>
                setClosedCursors([
                  ...closedCursors,
                  closedQuery.data!.next_cursor!,
                ])
              }
            >
              Next
            </button>
          </div>
        )}
      <div className="tmux-sessions-footer">
        {cleanupResult !== null && (
          <p className="notice" role="status">
            {cleanupResult === 0
              ? "No stopped sessions to remove."
              : `Removed ${cleanupResult} stopped ${cleanupResult === 1 ? "session" : "sessions"}.`}
          </p>
        )}
        <button
          id="remove-stopped-sessions"
          type="button"
          className="secondary"
          title="Remove sessions that are no longer running in tmux, across all accounts"
          aria-busy={busy === "cleanup"}
          disabled={busy !== null}
          onClick={() => void closeStaleSessions()}
        >
          {busy === "cleanup"
            ? "Removing stopped sessions…"
            : "Remove stopped sessions"}
        </button>
      </div>
      {terminalPreview.element}
      {resuming && (
        <ResumeSessionDialog
          conversation={resuming}
          onClose={() => setResuming(null)}
        />
      )}
      {stopping && (
        <StopSessionDialog
          id="stop-tmux-session-dialog"
          title="Stop this session?"
          description={`“${stopping.name}”, owned by ${stopping.user}, will be stopped. All running processes in its ${stopping.panes} pane(s) will be terminated.`}
          onConfirm={() => stop(stopping)}
          onClose={() => setStopping(null)}
        />
      )}
    </section>
  );
}
