import React, {
  useLayoutEffect,
  createContext,
  useContext,
  useEffect,
  useRef,
  useState,
} from "react";
import type { Dashboard } from "./api";
import { CommentPeek, commentLine } from "./rich_comment";
import { BranchName } from "./branch_name";
import { formatDateTime } from "./dates";
import { DirectoryPath, directoryRowLink } from "./directory_path";
import { PullRequestLink } from "./pull_request_link";
import { TicketLink } from "./ticket_link";
import { IconLabeled } from "./link_icons";
import {
  historyChanged,
  readTerminalHistory,
  type TerminalVisit,
} from "./terminal_history";
import { useSessionSnapshot } from "./workspace_sessions";
import { agentSessionName } from "./workspace_session_switcher";
import { harnessLabel, useHarnesses } from "./harnesses";
import { WorkspaceTerminals } from "./workspace_terminals";
import { WorkspaceContextHeader } from "./workspace_context";
import {
  closeSessionPanels,
  shownSession,
  useSessionPanelOpen,
} from "./session_panel";
import {
  navigate,
  parseSessionPath,
  showNotice,
  useLocationPath,
} from "./routes";
import { IconButton } from "./icon_button";
import { StopSessionDialog } from "./stop_session_dialog";
import { useCloseSession } from "./session_tabs";
import {
  fitFontSize,
  HOVER_DELAY_MS,
  loadTerminalPreview,
  useTerminalPreview,
} from "./terminal_preview";

const CARD_HOVER_DELAY_MS = 450;

// A frozen copy of the visit timeline that Back and Forward step through, so
// the visits they make don't reorder it.
type Timeline = { visits: TerminalVisit[]; index: number };

const TerminalHistoryContext = createContext<{
  dashboard?: Dashboard;
  select: (visit: TerminalVisit) => void;
  timeline: Timeline | null;
  navigate: (timeline: Timeline) => void;
} | null>(null);

export function TerminalHistoryProvider({
  dashboard,
  children,
}: {
  dashboard?: Dashboard;
  children?: React.ReactNode;
}) {
  const [selection, setSelection] = useState<{
    visit: TerminalVisit;
    sequence: number;
  } | null>(null);
  const selectionSequence = useRef(0);
  const [timeline, setTimeline] = useState<Timeline | null>(null);
  // Opening the session already on screen leaves its panel alone.
  const open = (visit: TerminalVisit) => {
    if (shownSession() === `${visit.kind}:${visit.sessionId}`) return;
    setSelection({ visit, sequence: ++selectionSequence.current });
  };
  const selected = selection?.visit;
  const directory = dashboard?.directories.find(
    (dir) => dir.id === selected?.directoryId,
  );
  const reservation = dashboard?.reservations.find(
    (r) => r.directoryId === directory?.id && !r.releasedAt,
  );
  const item = dashboard?.items.find((i) => i.id === reservation?.workItemId);
  return (
    <TerminalHistoryContext.Provider
      value={{
        dashboard,
        select: (visit) => {
          if (shownSession() === `${visit.kind}:${visit.sessionId}`) return;
          setTimeline(null);
          open(visit);
        },
        timeline,
        navigate: (next) => {
          setTimeline(next);
          open(next.visits[next.index]);
        },
      }}
    >
      {children}
      <SessionPathOpener
        dashboard={dashboard}
        open={(visit) => {
          setTimeline(null);
          open(visit);
        }}
      />
      {selected && directory && dashboard && (
        <WorkspaceTerminals
          key={selection.sequence}
          directory={directory}
          initialSession={selected}
          workItemId={item?.id}
          ticket={
            dashboard.tickets.find((t) => t.id === item?.ticketId) ||
            selected.ticket
          }
          repository={
            dashboard.repositories.find((r) => r.id === directory.repositoryId)
              ?.name
          }
          onClose={() => setSelection(null)}
        />
      )}
    </TerminalHistoryContext.Provider>
  );
}

// Opens the session a /sessions/<kind>/<id> path names, on load or after a
// link, Back or Forward; a path without a session closes any open one. A
// session that has ended leaves the Sessions list showing, with a notice.
function SessionPathOpener({
  dashboard,
  open,
}: {
  dashboard?: Dashboard;
  open: (visit: TerminalVisit) => void;
}) {
  const here = useLocationPath();
  const snapshot = useSessionSnapshot();
  const harnesses = useHarnesses().data;
  const linked = parseSessionPath(here.path);
  const key = linked && `${linked.kind}:${linked.sessionId}`;
  const ready = !!dashboard && snapshot.isSuccess;
  useEffect(() => {
    if (!linked) {
      if (shownSession()) closeSessionPanels();
      return;
    }
    if (!ready || shownSession() === key) return;
    const run =
      linked.kind === "agent"
        ? snapshot.data.runs.find((r) => r.session_id === linked.sessionId)
        : undefined;
    const shell =
      linked.kind === "shell"
        ? snapshot.data.terminals.find((t) => t.session_id === linked.sessionId)
        : undefined;
    const session = run ?? shell;
    const directory =
      session &&
      !session.closed &&
      dashboard.directories.find((d) => d.id === session.directory_id);
    if (!session || !directory) {
      showNotice("That session has ended or is no longer available.");
      navigate("/sessions", { replace: true });
      return;
    }
    open({
      sessionId: linked.sessionId,
      kind: linked.kind,
      directoryId: directory.id,
      directoryName:
        directory.title ||
        directory.path.split("/").filter(Boolean).at(-1) ||
        directory.path,
      path: directory.path,
      name: run ? run.name || agentSessionName(run, harnesses) : shell!.name,
      ticket: run?.ticket || undefined,
      visitedAt: Date.now(),
    });
  }, [here, ready]);
  return null;
}

// Opens a session in the terminal modal; null outside the provider.
export function useOpenSession() {
  const context = useContext(TerminalHistoryContext);
  if (!context?.dashboard) return null;
  const { dashboard, select } = context;
  return {
    dashboard,
    directory: (id: string) => dashboard.directories.find((d) => d.id === id),
    directoryAt: (path: string) =>
      dashboard.directories.find((d) => d.path === path),
    // The ticket of the work item that reserves a directory.
    ticket: (directoryId: string) => {
      const reservation = dashboard.reservations.find(
        (r) => r.directoryId === directoryId && !r.releasedAt,
      );
      const item = dashboard.items.find(
        (i) => i.id === reservation?.workItemId,
      );
      return dashboard.tickets.find((t) => t.id === item?.ticketId);
    },
    // A directory's comment, on one line.
    comment: (directoryId: string) =>
      commentLine(
        dashboard.directories.find((d) => d.id === directoryId)?.comment,
      ),
    ticketByIdentifier: (identifier: string) =>
      dashboard.tickets.find((t) => t.identifier === identifier),
    // A directory's own PR, else its work item's PR on the directory's branch.
    pullRequest: (directoryId: string) => {
      const dir = dashboard.directories.find((d) => d.id === directoryId);
      if (!dir) return undefined;
      if (dir.prUrl)
        return { url: dir.prUrl, number: dir.prNumber, title: dir.prTitle };
      const reservation = dashboard.reservations.find(
        (r) => r.directoryId === directoryId && !r.releasedAt,
      );
      const pr = dashboard.prs.find(
        (pr) =>
          pr.workItemId === reservation?.workItemId && pr.head === dir.branch,
      );
      return pr && { url: pr.url, number: pr.number, title: pr.title };
    },
    open: (visit: TerminalVisit) => select(visit),
  };
}

// The sidebar's Sessions menu. It opens to the right of its button, fixed to
// the viewport, so the scrolling sidebar does not clip it.
export function TerminalHistoryMenu({ id }: { id: string }) {
  const harnesses = useHarnesses().data;
  const context = useContext(TerminalHistoryContext);
  const [history, setHistory] = useState(readTerminalHistory);
  const details = useRef<HTMLDetailsElement>(null);
  const menu = useRef<HTMLDivElement>(null);
  const terminalPreview = useTerminalPreview(menu);
  const filterInput = useRef<HTMLInputElement>(null);
  const [filter, setFilter] = useState("");
  const snapshot = useSessionSnapshot();
  const stop = useStopSession("stop-menu-session-dialog");
  // Hovering the button opens the menu after the sidebar cards' delay, and
  // leaving closes it again. A click, or using the menu, keeps it open.
  const hoverTimer = useRef<number | undefined>(undefined);
  const openedByHover = useRef(false);
  const hoverOpen = () => {
    window.clearTimeout(hoverTimer.current);
    if (details.current?.open) return;
    hoverTimer.current = window.setTimeout(() => {
      if (!details.current || details.current.open) return;
      openedByHover.current = true;
      details.current.open = true;
    }, CARD_HOVER_DELAY_MS);
  };
  const hoverClose = (event: React.MouseEvent) => {
    window.clearTimeout(hoverTimer.current);
    // The terminal preview sits outside the menu but belongs to it.
    if ((event.relatedTarget as Element | null)?.closest?.(".terminal-preview"))
      return;
    if (!openedByHover.current) return;
    hoverTimer.current = window.setTimeout(() => {
      if (openedByHover.current && details.current)
        details.current.open = false;
    }, 300);
  };
  useEffect(() => () => window.clearTimeout(hoverTimer.current), []);
  useEffect(() => {
    const refresh = () => setHistory(readTerminalHistory());
    window.addEventListener(historyChanged, refresh);
    window.addEventListener("storage", refresh);
    const dismiss = (event: PointerEvent) => {
      // The preview sits outside the menu but belongs to it.
      if (
        details.current &&
        !details.current.contains(event.target as Node) &&
        !(event.target as Element).closest?.(
          ".terminal-preview, .comment-viewer",
        )
      )
        details.current.open = false;
    };
    document.addEventListener("pointerdown", dismiss);
    return () => {
      window.removeEventListener(historyChanged, refresh);
      window.removeEventListener("storage", refresh);
      document.removeEventListener("pointerdown", dismiss);
    };
  }, []);
  const dashboard = context?.dashboard;
  if (!dashboard || !context) return null;
  const shortName = (entry: TerminalVisit) => {
    const dir = dashboard.directories.find((d) => d.id === entry.directoryId);
    return (
      dir?.title ||
      dir?.path.split("/").filter(Boolean).at(-1) ||
      entry.directoryName
    );
  };
  // Every open session, with its last visit time from the history; 0 means
  // never visited.
  const visited = new Map(history.map((entry) => [sessionKey(entry), entry]));
  const directoryTicket = (directoryId: string) => {
    const reservation = dashboard.reservations.find(
      (r) => r.directoryId === directoryId && !r.releasedAt,
    );
    const item = dashboard.items.find((i) => i.id === reservation?.workItemId);
    return dashboard.tickets.find((t) => t.id === item?.ticketId);
  };
  const others = [
    ...(snapshot.data?.runs ?? [])
      .filter((run) => !run.closed)
      .map((run) => ({
        kind: "agent" as const,
        sessionId: run.session_id,
        directoryId: run.directory_id,
        name: run.name || agentSessionName(run, harnesses),
        ticket: run.ticket,
      })),
    ...(snapshot.data?.terminals ?? [])
      .filter((terminal) => !terminal.closed)
      .map((terminal) => ({
        kind: "shell" as const,
        sessionId: terminal.session_id,
        directoryId: terminal.directory_id,
        name: terminal.name,
        ticket: null,
      })),
  ].flatMap((session): TerminalVisit[] => {
    const dir = dashboard.directories.find((d) => d.id === session.directoryId);
    const key = `${session.kind}:${session.sessionId}`;
    if (!dir) return [];
    const visit = visited.get(key);
    const ticket = session.ticket || visit?.ticket || directoryTicket(dir.id);
    return [
      {
        ...session,
        directoryName: dir.title || dir.path,
        path: dir.path,
        ticket: ticket
          ? { identifier: ticket.identifier, url: ticket.url }
          : undefined,
        visitedAt: visit?.visitedAt ?? 0,
      },
    ];
  });
  const entryPr = (entry: TerminalVisit) => {
    const dir = dashboard.directories.find((d) => d.id === entry.directoryId);
    if (dir?.prUrl) return { url: dir.prUrl, number: dir.prNumber };
    const reservation = dashboard.reservations.find(
      (r) => r.directoryId === entry.directoryId && !r.releasedAt,
    );
    return dashboard.prs.find(
      (pr) =>
        pr.workItemId === reservation?.workItemId && pr.head === dir?.branch,
    );
  };
  const query = filter.trim().toLowerCase();
  const entries = query
    ? others.filter((entry) => {
        const pr = entryPr(entry);
        const prNumber = pr?.number ?? pr?.url.match(/\/pull\/(\d+)/)?.[1];
        return [
          shortName(entry),
          entry.name,
          entry.ticket?.identifier,
          prNumber != null ? `PR #${prNumber}` : undefined,
        ].some((value) => value?.toLowerCase().includes(query));
      })
    : others;
  // Directories by their most recent session visit, each with its sessions
  // newest first.
  const byDirectory = new Map<string, TerminalVisit[]>();
  for (const entry of entries)
    byDirectory.set(entry.directoryId, [
      ...(byDirectory.get(entry.directoryId) || []),
      entry,
    ]);
  const groups = [...byDirectory]
    .map(([directoryId, visits]) => ({
      directoryId,
      visits: [...visits].sort((a, b) => b.visitedAt - a.visitedAt),
    }))
    .sort((a, b) => b.visits[0].visitedAt - a.visits[0].visitedAt);
  return (
    <>
      <details
        className="terminal-history terminal-history-beside"
        ref={details}
        onMouseEnter={() => window.clearTimeout(hoverTimer.current)}
        onMouseLeave={hoverClose}
        onPointerDown={(event) => {
          // A click on the button keeps a hover-opened menu open.
          if (
            openedByHover.current &&
            (event.target as Element).closest("summary")
          ) {
            openedByHover.current = false;
            event.currentTarget.addEventListener(
              "click",
              (click) => click.preventDefault(),
              { once: true, capture: true },
            );
            return;
          }
          openedByHover.current = false;
        }}
        onToggle={() => {
          const hovered = openedByHover.current;
          if (!details.current?.open) openedByHover.current = false;
          setFilter("");
          terminalPreview.hide();
          const summary = details.current?.querySelector("summary");
          if (details.current?.open && summary && menu.current) {
            // Spans the sidebar's height, less the CSS margin, beside it.
            const rect = summary.getBoundingClientRect();
            menu.current.style.left = `${rect.right + 12}px`;
          }
          // Opening on hover leaves focus where it was.
          if (details.current?.open && !hovered) filterInput.current?.focus();
        }}
        onKeyDown={(event) => {
          if (event.key === "Escape" && details.current?.open) {
            event.stopPropagation();
            event.preventDefault();
            details.current.open = false;
            details.current.querySelector("summary")?.focus();
          }
        }}
      >
        <summary
          id={id}
          className="quiet"
          aria-label="Sessions"
          onMouseEnter={hoverOpen}
        >
          <span className="hero-command-line size-5" aria-hidden="true" />
        </summary>
        <div
          ref={menu}
          className="terminal-history-menu"
          aria-label="Recently visited terminals"
        >
          <div className="terminal-history-header">
            <strong>Sessions</strong>
            <small className="muted">
              Open sessions, most recently visited first
            </small>
            {others.length > 0 && (
              <input
                ref={filterInput}
                id={`${id}-filter`}
                type="search"
                className="terminal-history-filter"
                aria-label="Filter by directory, session name, ticket ID, or PR number"
                placeholder="Directory, session, ticket ID, or PR#…"
                value={filter}
                onChange={(event) => setFilter(event.target.value)}
              />
            )}
          </div>
          {others.length === 0 && (
            <p className="muted">
              {snapshot.isPending
                ? "Loading…"
                : snapshot.isError
                  ? "Unable to load sessions."
                  : "No other open sessions."}
            </p>
          )}
          {others.length > 0 && entries.length === 0 && (
            <p className="muted">No sessions match your search.</p>
          )}
          {groups.map(({ directoryId, visits }) => {
            const first = visits[0];
            const comment = dashboard.directories.find(
              (d) => d.id === directoryId,
            )?.comment;
            const pr = entryPr(first);
            const ticket = visits.find((entry) => entry.ticket)?.ticket;
            const dir = dashboard.directories.find((d) => d.id === directoryId);
            const rowLink = directoryRowLink(directoryId, shortName(first));
            return (
              <section
                className="terminal-history-group"
                key={directoryId}
                aria-label={shortName(first)}
              >
                <div className="terminal-history-group-header">
                  <DirectoryPath
                    path={first.path}
                    title={shortName(first)}
                    nameClassName="terminal-history-name"
                    link={{
                      ...rowLink,
                      // Closes the menu once the row is on its way.
                      onClick: (event) => {
                        rowLink.onClick(event);
                        if (event.defaultPrevented && details.current)
                          details.current.open = false;
                      },
                    }}
                  />
                  <div className="terminal-history-links">
                    <IconLabeled kind="ticket">
                      {ticket ? (
                        <TicketLink
                          ticket={
                            dashboard.tickets.find(
                              (t) => t.identifier === ticket.identifier,
                            ) || ticket
                          }
                        />
                      ) : (
                        <small className="muted">No ticket</small>
                      )}
                    </IconLabeled>
                  </div>
                  {dir?.repositoryId && (
                    <IconLabeled kind="branch">
                      <BranchName
                        branch={dir.branch}
                        repositoryId={dir.repositoryId}
                      />
                    </IconLabeled>
                  )}
                  {comment && (
                    <CommentPeek
                      comment={comment}
                      label="Directory notes"
                      directoryId={directoryId}
                      className="terminal-history-comment"
                    />
                  )}
                  {pr && (
                    <div className="terminal-history-links">
                      <PullRequestLink href={pr.url} icon refreshable={false}>
                        #{pr.number}
                      </PullRequestLink>
                    </div>
                  )}
                </div>
                {visits.map((entry) => {
                  const run =
                    entry.kind === "agent"
                      ? snapshot.data?.runs.find(
                          (r) => r.session_id === entry.sessionId,
                        )
                      : undefined;
                  const openEntry = () => {
                    terminalPreview.hide();
                    if (details.current) details.current.open = false;
                    context.select(entry);
                  };
                  const target = {
                    ...entry,
                    open: openEntry,
                    comment: commentLine(comment),
                  };
                  return (
                    <div
                      className="terminal-history-entry"
                      key={sessionKey(entry)}
                      {...terminalPreview.hoverProps(target)}
                    >
                      <button type="button" onClick={openEntry}>
                        <span>
                          {entry.name} ·{" "}
                          {entry.kind === "shell"
                            ? "Terminal"
                            : run
                              ? harnessLabel(harnesses, run.agent)
                              : "Agent"}
                        </span>
                        {entry.visitedAt ? (
                          <time
                            dateTime={new Date(entry.visitedAt).toISOString()}
                          >
                            Last visited {formatDateTime(entry.visitedAt)}
                          </time>
                        ) : (
                          <small className="muted">Not visited yet</small>
                        )}
                      </button>
                      <StopSessionButton
                        id={`stop-menu-session-${entry.kind}-${entry.sessionId}`}
                        name={entry.name}
                        onClick={() => {
                          terminalPreview.hide();
                          stop.request(entry, entry.name);
                        }}
                      />
                    </div>
                  );
                })}
              </section>
            );
          })}
        </div>
      </details>
      {terminalPreview.element}
      {stop.element}
    </>
  );
}

function useTerminalHistory() {
  const [history, setHistory] = useState(readTerminalHistory);
  useEffect(() => {
    const refresh = () => setHistory(readTerminalHistory());
    window.addEventListener(historyChanged, refresh);
    window.addEventListener("storage", refresh);
    return () => {
      window.removeEventListener(historyChanged, refresh);
      window.removeEventListener("storage", refresh);
    };
  }, []);
  return history;
}

// Whether a visited session's directory is listed and the session is still open.
function sessionAvailable(
  entry: TerminalVisit,
  dashboard: Dashboard | undefined,
  snapshot: ReturnType<typeof useSessionSnapshot>["data"],
) {
  return (
    !!dashboard?.directories.some((d) => d.id === entry.directoryId) &&
    !!(entry.kind === "shell"
      ? snapshot?.terminals.some(
          (t) =>
            t.session_id === entry.sessionId &&
            t.directory_id === entry.directoryId &&
            !t.closed,
        )
      : snapshot?.runs.some(
          (r) =>
            r.session_id === entry.sessionId &&
            r.directory_id === entry.directoryId &&
            !r.closed,
        ))
  );
}

const sessionKey = (entry: TerminalVisit) => `${entry.kind}:${entry.sessionId}`;

// Back and Forward through sessions by last visit, like browser history.
export function SessionHistoryButtons({
  id,
  current,
  onSelect,
  disabled = false,
}: {
  id: string;
  // Session key ("kind:id") of the tab already open.
  current?: string | null;
  onSelect?: () => void;
  disabled?: boolean;
}) {
  const context = useContext(TerminalHistoryContext);
  const snapshot = useSessionSnapshot();
  const history = useTerminalHistory();
  if (!context?.dashboard) return null;
  const { dashboard } = context;
  // The frozen timeline only applies while its session is the one shown;
  // reaching a session any other way starts over from the visit order.
  const timeline =
    context.timeline &&
    sessionKey(context.timeline.visits[context.timeline.index]) === current
      ? context.timeline
      : {
          visits: history,
          index: history.findIndex((entry) => sessionKey(entry) === current),
        };
  const step = (direction: 1 | -1) => {
    for (
      let index = timeline.index + direction;
      index >= 0 && index < timeline.visits.length;
      index += direction
    ) {
      const entry = timeline.visits[index];
      if (
        sessionKey(entry) !== current &&
        sessionAvailable(entry, dashboard, snapshot.data)
      )
        return index;
    }
    return -1;
  };
  const button = (direction: 1 | -1) => {
    const index = step(direction);
    const entry = timeline.visits[index];
    const directory = dashboard.directories.find(
      (d) => d.id === entry?.directoryId,
    );
    const name = direction === 1 ? "Previous" : "Next";
    return (
      <IconButton
        id={`${id}-${name.toLowerCase()}`}
        icon={direction === 1 ? "hero-arrow-left" : "hero-arrow-right"}
        label={
          entry
            ? `${name} session: ${directory?.title || entry.directoryName} · ${entry.name}`
            : `No ${name.toLowerCase()} session`
        }
        disabled={disabled || !entry}
        onClick={() => {
          if (!entry) return;
          onSelect?.();
          context.navigate({ visits: timeline.visits, index });
        }}
      />
    );
  };
  return (
    <>
      {button(1)}
      {button(-1)}
    </>
  );
}

// Hover text for the sidebar's Sessions item and its menu button.
export const SESSIONS_NAV_HINT =
  "Show all sessions.\nThe sessions listed below are only the most recently used session in each directory.";

// The sidebar's Session item: current while a session panel is open, and
// otherwise reopens the most recently visited session that is still open.
export function SessionNavButton() {
  const context = useContext(TerminalHistoryContext);
  const open = useSessionPanelOpen();
  const snapshot = useSessionSnapshot();
  const history = useTerminalHistory();
  const sessionName = useSessionName();
  const directoryName = useDirectoryName();
  const tooltip = useSidebarTooltip("nav-session-tooltip");
  const stop = useStopSession("stop-nav-session-dialog");
  // The open panel's session is the latest visit, so this is also the session shown.
  const last = history.find((entry) =>
    sessionAvailable(entry, context?.dashboard, snapshot.data),
  );
  return (
    <>
      <button
        id="nav-session"
        aria-current={open ? "page" : undefined}
        disabled={!open && !last}
        title={last ? undefined : "Open a session from Workspace or Sessions"}
        {...(last &&
          tooltip.props(
            sessionTooltip(sessionName(last), last, context?.dashboard, () => {
              tooltip.hide();
              stop.request(last, sessionName(last));
            }),
            () => {
              if (!open) context?.select(last);
            },
          ))}
        onClick={() => {
          tooltip.hide();
          if (!open && last) context?.select(last);
        }}
      >
        <span aria-hidden>
          <span className="hero-command-line size-3.5" />
        </span>
        {last ? (
          <SidebarSessionLabel
            directory={directoryName(last)}
            name={sessionName(last)}
          />
        ) : (
          <span className="sidebar-session-name">Session</span>
        )}
      </button>
      {tooltip.element}
      {stop.element}
    </>
  );
}

// Hover card for a sidebar session: its name, then the same directory, ticket,
// branch and PR links as the session's own header.
function sessionTooltip(
  label: string,
  entry: TerminalVisit,
  dashboard: Dashboard | undefined,
  onStop: () => void,
) {
  const comment = dashboard?.directories.find(
    (d) => d.id === entry.directoryId,
  )?.comment;
  return (
    <>
      <div className="sidebar-session-card-title">
        <span className="sidebar-session-card-name">{label}</span>
        <StopSessionButton
          id={`stop-card-session-${entry.kind}-${entry.sessionId}`}
          name={label}
          onClick={onStop}
        />
      </div>
      <SessionHeaderLinks
        entry={entry}
        dashboard={dashboard}
        refreshable={false}
      />
      {comment && (
        <CommentPeek
          comment={comment}
          label="Directory notes"
          directoryId={entry.directoryId}
          className="sidebar-session-card-comment"
        />
      )}
      <SessionCardPreview
        key={sessionKey(entry)}
        kind={entry.kind}
        sessionId={entry.sessionId}
      />
    </>
  );
}

// The directory, ticket, branch and PR links of a session's own header.
export function SessionHeaderLinks({
  entry,
  dashboard,
  linkDirectory = true,
  refreshable = true,
}: {
  entry: TerminalVisit;
  dashboard?: Dashboard;
  // Makes the directory name a link to its Directories row.
  linkDirectory?: boolean;
  // False leaves out the PR refresh button.
  refreshable?: boolean;
}) {
  const dir = dashboard?.directories.find((d) => d.id === entry.directoryId);
  const reservation = dashboard?.reservations.find(
    (r) => r.directoryId === entry.directoryId && !r.releasedAt,
  );
  const item = dashboard?.items.find((i) => i.id === reservation?.workItemId);
  const ticket =
    dashboard?.tickets.find((t) => t.id === item?.ticketId) ||
    (entry.ticket &&
      (dashboard?.tickets.find(
        (t) => t.identifier === entry.ticket!.identifier,
      ) ||
        entry.ticket));
  const prUrl =
    dir?.prUrl ||
    dashboard?.prs.find(
      (pr) => pr.workItemId === item?.id && pr.head === dir?.branch,
    )?.url;
  return (
    <WorkspaceContextHeader
      showPath={false}
      refreshable={refreshable}
      directory={
        dir
          ? {
              title: dir.title,
              path: dir.path,
              branch: dir.branch,
              repositoryId: dir.repositoryId,
            }
          : { title: entry.directoryName, path: entry.path }
      }
      ticket={ticket || undefined}
      prUrl={prUrl}
      directoryLink={
        linkDirectory
          ? directoryRowLink(
              entry.directoryId,
              dir?.title ||
                dir?.path.split("/").filter(Boolean).at(-1) ||
                entry.directoryName,
            )
          : undefined
      }
    />
  );
}

// Width of the hover card's terminal preview: as wide as the session's own
// preview, within the window beside the sidebar.
const cardPreviewWidth = () => Math.min(720, window.innerWidth - 300);

// The session's visible terminal screen, shown under the hover card's links
// once the pointer has rested on the session as long as other previews wait.
function SessionCardPreview({
  kind,
  sessionId,
}: {
  kind: TerminalVisit["kind"];
  sessionId: string;
}) {
  const [preview, setPreview] = useState<{
    output?: string;
    error?: string;
  } | null>(null);
  useEffect(() => {
    let live = true;
    const timer = window.setTimeout(() => {
      setPreview({});
      loadTerminalPreview({ kind, sessionId })
        .then((output) => live && setPreview({ output }))
        .catch(
          (failure: unknown) =>
            live &&
            setPreview({
              error:
                failure instanceof Error
                  ? failure.message
                  : "The terminal preview is unavailable.",
            }),
        );
    }, HOVER_DELAY_MS);
    return () => {
      live = false;
      window.clearTimeout(timer);
    };
  }, [kind, sessionId]);
  if (!preview) return null;
  const width = cardPreviewWidth();
  return (
    <div className="sidebar-session-card-preview" style={{ width }}>
      {preview.output !== undefined ? (
        <pre style={{ fontSize: fitFontSize(preview.output, width) }}>
          {preview.output || " "}
        </pre>
      ) : (
        <p className="terminal-preview-status">
          {preview.error ?? "Loading preview…"}
        </p>
      )}
    </div>
  );
}

// A card fixed beside the hovered sidebar item, so the scrolling sidebar does
// not clip it. It stays open while the pointer moves onto it, so its links
// can be clicked.
function useSidebarTooltip(id: string) {
  const [tip, setTip] = useState<{
    content: React.ReactNode;
    open: () => void;
    top: number;
    left: number;
  } | null>(null);
  const hideTimer = useRef<number | undefined>(undefined);
  // Hovering waits before showing a card, so passing over the sidebar doesn't
  // open one; once a card shows, moving to another item switches at once.
  const showTimer = useRef<number | undefined>(undefined);
  const keep = () => {
    window.clearTimeout(hideTimer.current);
    window.clearTimeout(showTimer.current);
  };
  // Opening a session reorders the sidebar under a still pointer, which enters
  // another item; after `hide` the card stays shut until the pointer moves or
  // a key is pressed.
  const suppressed = useRef(false);
  const release = useRef<(() => void) | undefined>(undefined);
  const hide = () => {
    keep();
    setTip(null);
    if (suppressed.current) return;
    suppressed.current = true;
    let start: { x: number; y: number } | undefined;
    const moved = (event: PointerEvent) => {
      start ??= { x: event.clientX, y: event.clientY };
      const distance = Math.hypot(
        event.clientX - start.x,
        event.clientY - start.y,
      );
      if (distance > 4) unsuppress();
    };
    const unsuppress = () => {
      suppressed.current = false;
      window.removeEventListener("pointermove", moved);
      window.removeEventListener("keydown", unsuppress);
      release.current = undefined;
    };
    window.addEventListener("pointermove", moved);
    window.addEventListener("keydown", unsuppress);
    release.current = unsuppress;
  };
  useEffect(() => () => release.current?.(), []);
  const hideSoon = () => {
    keep();
    hideTimer.current = window.setTimeout(() => setTip(null), 150);
  };
  useEffect(() => keep, []);
  // `open` runs when the card itself is clicked, outside its links and buttons.
  const props = (content: React.ReactNode, open: () => void) => {
    const show = (event: React.SyntheticEvent<HTMLElement>) => {
      if (suppressed.current) return;
      keep();
      const rect = event.currentTarget.getBoundingClientRect();
      setTip({ content, open, top: rect.top - 8, left: rect.right + 10 });
    };
    const showSoon = (event: React.MouseEvent<HTMLElement>) => {
      if (tip) return show(event);
      if (suppressed.current) return;
      keep();
      const target = event.currentTarget;
      showTimer.current = window.setTimeout(() => {
        const rect = target.getBoundingClientRect();
        setTip({ content, open, top: rect.top - 8, left: rect.right + 10 });
      }, CARD_HOVER_DELAY_MS);
    };
    return {
      "aria-describedby": tip ? id : undefined,
      onMouseEnter: showSoon,
      onFocus: show,
      onMouseLeave: hideSoon,
      onBlur: hideSoon,
    };
  };
  // Starts level with the item and moves up as the preview grows, so it stays
  // in the window.
  const card = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const element = card.current;
    if (!element || !tip) return;
    const place = () => {
      const top = Math.max(
        12,
        Math.min(tip.top, window.innerHeight - element.offsetHeight - 12),
      );
      element.style.top = `${top}px`;
    };
    const observer = new ResizeObserver(place);
    observer.observe(element);
    place();
    return () => observer.disconnect();
  }, [tip]);
  const element = tip && (
    <div
      ref={card}
      id={id}
      role="tooltip"
      className="sidebar-session-card"
      title="Open this session"
      style={{ top: tip.top, left: tip.left }}
      onClick={(event) => {
        if ((event.target as Element).closest("a, button")) return;
        hide();
        tip.open();
      }}
      onMouseEnter={keep}
      onMouseLeave={hideSoon}
      onFocus={keep}
      onBlur={hideSoon}
    >
      {tip.content}
    </div>
  );
  return { props, hide, element };
}

// A session's current name; a rename since the visit is not in the history.
function useSessionName() {
  const harnesses = useHarnesses().data;
  const snapshot = useSessionSnapshot();
  return (entry: TerminalVisit) => {
    if (entry.kind === "shell")
      return (
        snapshot.data?.terminals.find((t) => t.session_id === entry.sessionId)
          ?.name || entry.name
      );
    const run = snapshot.data?.runs.find(
      (r) => r.session_id === entry.sessionId,
    );
    return run ? run.name || agentSessionName(run, harnesses) : entry.name;
  };
}

// A session's directory name, as the Sessions menu shows it.
function useDirectoryName() {
  const context = useContext(TerminalHistoryContext);
  return (entry: TerminalVisit) => {
    const dir = context?.dashboard?.directories.find(
      (d) => d.id === entry.directoryId,
    );
    return (
      dir?.title ||
      dir?.path.split("/").filter(Boolean).at(-1) ||
      entry.directoryName
    );
  };
}

// A sidebar session's label: its directory, then its name, each cut short
// with an ellipsis when the sidebar is too narrow for it. The directory is cut
// here rather than by CSS, whose ellipsis leaves the box at its flex width and
// so a gap before the separator.
function SidebarSessionLabel({
  directory,
  name,
}: {
  directory: string;
  name: string;
}) {
  const directoryRef = useRef<HTMLSpanElement>(null);
  useLayoutEffect(() => {
    const element = directoryRef.current;
    const container = element?.parentElement?.parentElement;
    if (!element || !container) return;
    const fit = () => {
      element.textContent = directory;
      element.style.flex = "";
      const available = element.clientWidth;
      if (element.scrollWidth <= available) return;
      // The longest prefix that still fits with its ellipsis.
      let low = 0;
      let high = directory.length - 1;
      while (low < high) {
        const mid = Math.ceil((low + high) / 2);
        element.textContent = `${directory.slice(0, mid).trimEnd()}…`;
        if (element.scrollWidth <= available) low = mid;
        else high = mid - 1;
      }
      element.textContent = `${directory.slice(0, low).trimEnd()}…`;
      element.style.flex = "none";
    };
    const observer = new ResizeObserver(fit);
    observer.observe(container);
    fit();
    return () => observer.disconnect();
  }, [directory, name]);
  return (
    <span className="sidebar-session-name">
      <span
        ref={directoryRef}
        className="sidebar-session-directory"
        title={directory}
      />
      <span className="sidebar-session-separator" aria-hidden>
        ·
      </span>
      <span className="sidebar-session-terminal">{name}</span>
    </span>
  );
}

// The sidebar's recent sessions after the current one: one per directory, by
// name, as many as fit above Settings.
export function RecentSessionLinks() {
  const context = useContext(TerminalHistoryContext);
  const snapshot = useSessionSnapshot();
  const history = useTerminalHistory();
  const name = useSessionName();
  const directoryName = useDirectoryName();
  const tooltip = useSidebarTooltip("nav-recent-session-tooltip");
  const stop = useStopSession("stop-recent-session-dialog");
  const list = useRef<HTMLUListElement>(null);
  const [fitting, setFitting] = useState(Infinity);
  // Like the Sessions menu: directories by most recent visit, each shown by its
  // most recently visited session. The first is the current session's.
  const seen = new Set<string>();
  const recent = history
    .filter((entry) =>
      sessionAvailable(entry, context?.dashboard, snapshot.data),
    )
    .filter((entry) => {
      if (seen.has(entry.directoryId)) return false;
      seen.add(entry.directoryId);
      return true;
    })
    .slice(1);
  // Items below the list's bottom edge are hidden whole, never cut in half.
  useLayoutEffect(() => {
    const element = list.current;
    if (!element) return;
    const measure = () => {
      const items = [...element.children] as HTMLElement[];
      const fit = items.findIndex(
        (item) => item.offsetTop + item.offsetHeight > element.clientHeight,
      );
      setFitting(fit === -1 ? items.length : fit);
    };
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    measure();
    return () => observer.disconnect();
  }, [recent.length]);
  if (!context || recent.length === 0) return null;
  return (
    <>
      <ul
        ref={list}
        id="nav-recent-sessions"
        className="sidebar-recent-sessions"
      >
        {recent.map((entry, index) => {
          const label = name(entry);
          return (
            <li
              key={sessionKey(entry)}
              data-overflow={index >= fitting || undefined}
            >
              <button
                type="button"
                id={`nav-recent-session-${entry.kind}-${entry.sessionId}`}
                {...tooltip.props(
                  sessionTooltip(label, entry, context.dashboard, () => {
                    tooltip.hide();
                    stop.request(entry, label);
                  }),
                  () => context.select(entry),
                )}
                onClick={() => {
                  tooltip.hide();
                  context.select(entry);
                }}
              >
                <span aria-hidden>
                  <span className="hero-command-line size-3.5" />
                </span>
                <SidebarSessionLabel
                  directory={directoryName(entry)}
                  name={label}
                />
              </button>
            </li>
          );
        })}
      </ul>
      {tooltip.element}
      {stop.element}
    </>
  );
}

function StopSessionButton({
  id,
  name,
  onClick,
}: {
  id: string;
  name: string;
  onClick: () => void;
}) {
  return (
    <button
      id={id}
      type="button"
      className="session-stop-button"
      aria-label={`Stop ${name}`}
      title="Stop session"
      onClick={(event) => {
        event.stopPropagation();
        onClick();
      }}
    >
      {/* The power icon the Sessions table's stop buttons use. */}
      <svg
        width="16"
        height="16"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth="1.8"
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <path d="M12 3v9M18.36 6.64a9 9 0 1 1-12.73 0" />
      </svg>
    </button>
  );
}

// Asks before stopping a session. The dialog belongs to the caller rather than
// the hover card or menu entry that asked, so it outlives them.
function useStopSession(id: string) {
  const context = useContext(TerminalHistoryContext);
  const closeSession = useCloseSession();
  const [target, setTarget] = useState<{
    entry: TerminalVisit;
    name: string;
  } | null>(null);
  const [error, setError] = useState("");
  const element = (
    <>
      {target && (
        <StopSessionDialog
          id={id}
          title="Stop this session?"
          description={`“${target.name}” and its running processes will be stopped.`}
          onConfirm={() =>
            closeSession(target.entry).catch((failure: unknown) =>
              setError(
                failure instanceof Error
                  ? failure.message
                  : "The session could not be stopped.",
              ),
            )
          }
          onClose={() => setTarget(null)}
        >
          <SessionHeaderLinks
            entry={target.entry}
            dashboard={context?.dashboard}
            linkDirectory={false}
          />
        </StopSessionDialog>
      )}
      {error && (
        <p className="session-stop-error" role="alert">
          {error}
          <button
            type="button"
            className="quiet small"
            onClick={() => setError("")}
          >
            Dismiss
          </button>
        </p>
      )}
    </>
  );
  return {
    request: (entry: TerminalVisit, name: string) => {
      setError("");
      setTarget({ entry, name });
    },
    element,
  };
}
