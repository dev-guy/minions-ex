import React, { useEffect, useRef, useState } from "react";
import {
  keepPreviousData,
  useMutation,
  useQuery,
  useQueryClient,
  type QueryClient,
} from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import type { Run } from "./agent_actions";
import { ElapsedTime } from "./elapsed_time";
import { SessionHeaderLinks, useOpenSession } from "./terminal_history_menu";
import type { TerminalVisit } from "./terminal_history";
import { agentSessionName } from "./workspace_session_switcher";
import { harnessLabel, useHarnesses, type Harness } from "./harnesses";
import { HarnessChip } from "./harness_chip";
import { useSessionSnapshot, workspaceSessionsKey } from "./workspace_sessions";
import {
  agentAction,
  ResumeForm,
  unavailable,
  type Conversation,
  type ResumeSettings,
} from "./resume_conversation";
import { useTopBarPopup, useTopBarPopupOpened } from "./top_bar_popups";
import { SHOW_DIRECTORY_ROW } from "./directory_path";
import { useTerminalPreview } from "./terminal_preview";

type TerminalPreviewControl = ReturnType<typeof useTerminalPreview>;

// One thing an agent is waiting on: an approval, a question asked mid-turn, or a
// finished turn awaiting the next prompt. The inbox, not a toast, is the record: an item stays until the
// operator closes it or the agent moves on, and closing it never reaches the
// terminal.
export type InboxItem = {
  id: string;
  eventId: string;
  provider: string;
  // The launch's harness key, which the chip shows.
  harness: string;
  kind: string;
  toolLabel: string | null;
  occurredAt: string;
  receivedAt: string;
  seenAt: string | null;
  closedAt: string | null;
  closeReason: string | null;
  sessionId: string | null;
};
type Health = {
  enabled: boolean;
  degraded: boolean;
  backlog: number;
  quarantined: number;
  message: string | null;
};

const FIELDS = [
  "id",
  "eventId",
  "provider",
  "harness",
  "kind",
  "toolLabel",
  "occurredAt",
  "receivedAt",
  "seenAt",
  "closedAt",
  "closeReason",
  "sessionId",
] as const;
const attentionKey = ["agent-inbox", "attention"] as const;
const historyKey = ["agent-inbox", "history"] as const;
const HISTORY_PAGE_SIZE = 10;
type HistoryPage = { results: InboxItem[]; count: number; hasMore: boolean };
const healthKey = ["agent-inbox", "health"] as const;
const conversationsKey = ["agent-inbox", "conversations"] as const;
// The drainer runs every half second, so new items show within two seconds.
const LIVE_POLL_MS = 1_500;
const TOAST_MS = 20_000;

const NOTICES: Record<string, string> = {
  approval_requested: "is asking for approval",
  question_asked: "is asking you a question",
};
const TITLES: Record<string, string> = {
  approval_requested: "Tool approval requested",
  question_asked: "Question for you",
};

// "Antigravity is asking you a question", from the item's harness label.
const itemNotice = (item: InboxItem, harnesses: Harness[] | undefined) =>
  `${harnessLabel(harnesses, item.harness)} ${
    NOTICES[item.kind] ?? "is waiting for your input"
  }`;

// Browser notifications reach the operator when this tab is not in front. They
// need the operator's permission; the in-page toasts show either way.
type Permission = NotificationPermission | "unsupported";
const notificationsSupported = () =>
  typeof Notification !== "undefined" && window.isSecureContext;
const currentPermission = (): Permission =>
  notificationsSupported() ? Notification.permission : "unsupported";

function useNotificationPermission() {
  const [permission, setPermission] = useState(currentPermission);
  useEffect(() => {
    // Picks up a change made in the browser's site settings.
    const sync = () => setPermission(currentPermission());
    window.addEventListener("focus", sync);
    document.addEventListener("visibilitychange", sync);
    return () => {
      window.removeEventListener("focus", sync);
      document.removeEventListener("visibilitychange", sync);
    };
  }, []);
  const request = async () => {
    if (!notificationsSupported()) return;
    setPermission(await Notification.requestPermission());
  };
  return { permission, request };
}

// The system notification for each item, by item ID, so it can be closed once
// the item leaves the inbox.
const browserNotices = new Map<string, Notification>();

function showBrowserNotice(
  item: InboxItem,
  title: string,
  body: string,
  onClick: () => void,
) {
  if (currentPermission() !== "granted") return;
  // The page is in front, so its own toast is enough.
  if (!document.hidden && document.hasFocus()) return;
  try {
    const notice = new Notification(
      item.toolLabel ? `${title} · ${item.toolLabel}` : title,
      { body, tag: `agent-inbox-${item.id}` },
    );
    notice.onclick = () => {
      window.focus();
      onClick();
      notice.close();
    };
    notice.onclose = () => browserNotices.delete(item.id);
    browserNotices.set(item.id, notice);
  } catch {
    /* Some browsers allow notifications only from a service worker. */
  }
}

function closeBrowserNotices(keep: Set<string>) {
  for (const [id, notice] of browserNotices)
    if (!keep.has(id)) {
      notice.close();
      browserNotices.delete(id);
    }
}

function NotificationOptIn({ id }: { id: string }) {
  const { permission, request } = useNotificationPermission();
  if (permission === "unsupported") return null;
  if (permission === "granted")
    return (
      <p id={id} className="agent-inbox-notify">
        Browser notifications are on when this tab isn't in front.
      </p>
    );
  if (permission === "denied")
    return (
      <p id={id} className="agent-inbox-notify">
        Browser notifications are blocked. Allow them in this site's browser
        settings to get alerts while you're in another tab or app.
      </p>
    );
  return (
    <p id={id} className="agent-inbox-notify">
      <button
        id={`${id}-enable`}
        type="button"
        className="secondary small"
        onClick={() => void request()}
      >
        Turn on browser notifications
      </button>
      <span>Get alerts while you're in another tab or app.</span>
    </p>
  );
}

function useHealth() {
  return useQuery({
    queryKey: healthKey,
    queryFn: async () =>
      (await unwrap(
        rpc.agentNotificationHealth({ headers: headers() }),
      )) as Health,
    refetchInterval: 5_000,
    staleTime: 0,
  });
}

// Open items stay readable after the feature is turned off; only live polling stops.
function useInbox(live: boolean) {
  const interval = live ? LIVE_POLL_MS : 60_000;
  return useQuery({
    queryKey: attentionKey,
    queryFn: () =>
      unwrap(
        rpc.listAgentNotificationsNeedingAttention({
          headers: headers(),
          fields: [...FIELDS],
        }),
      ) as Promise<InboxItem[]>,
    refetchInterval: interval,
    staleTime: 0,
  });
}

const unseenCount = (items: InboxItem[]) =>
  items.filter((item) => !item.seenAt).length;

function replaceItem(cache: QueryClient, item: InboxItem) {
  cache.setQueryData<InboxItem[]>(attentionKey, (items) =>
    items?.map((old) => (old.id === item.id ? item : old)),
  );
}

function useInboxActions() {
  const cache = useQueryClient();
  const refresh = () => cache.invalidateQueries({ queryKey: ["agent-inbox"] });
  const seen = useMutation({
    mutationFn: (id: string) =>
      unwrap(
        rpc.markAgentNotificationSeen({
          headers: headers(),
          identity: id,
          fields: [...FIELDS],
        }),
      ) as Promise<InboxItem>,
    onSuccess: (item) => replaceItem(cache, item),
    onSettled: refresh,
  });
  const unread = useMutation({
    mutationFn: (id: string) =>
      unwrap(
        rpc.markAgentNotificationUnread({
          headers: headers(),
          identity: id,
          fields: [...FIELDS],
        }),
      ) as Promise<InboxItem>,
    onSuccess: (item) => replaceItem(cache, item),
    onSettled: refresh,
  });
  const close = useMutation({
    mutationFn: (id: string) =>
      unwrap(
        rpc.closeAgentNotification({
          headers: headers(),
          identity: id,
          fields: [...FIELDS],
        }),
      ) as Promise<InboxItem>,
    onSettled: refresh,
  });
  return { seen, unread, close };
}

// Items no longer waiting on the operator, most recent first, one page at a time.
function useHistory(offset: number) {
  return useQuery({
    queryKey: [...historyKey, offset],
    queryFn: () =>
      unwrap(
        rpc.listAgentNotificationHistory({
          headers: headers(),
          fields: [...FIELDS],
          page: { limit: HISTORY_PAGE_SIZE, offset, count: true },
        }),
      ) as Promise<HistoryPage>,
    placeholderData: keepPreviousData,
  });
}

// An ended session's conversation as its newest launch, with the directory it
// ran in.
type ItemConversation = Conversation & {
  for_session_id: string;
  directory_id: string;
};
type ConversationLookup = {
  find: (item: InboxItem) => ItemConversation | undefined;
  pending: boolean;
};

// The conversations behind the items whose own terminal has ended, so each can
// open its newest launch or resume.
function useConversations(items: InboxItem[]): ConversationLookup {
  const runs = useSessionSnapshot().data?.runs;
  const ids = runs
    ? [
        ...new Set(
          items
            .map((item) => item.sessionId)
            .filter(
              (id): id is string =>
                !!id &&
                runs.find((run) => run.session_id === id)?.closed !== false,
            ),
        ),
      ].sort()
    : [];
  const query = useQuery({
    queryKey: [...conversationsKey, ids],
    queryFn: () =>
      agentAction<{ rows: ItemConversation[] }>("session_conversations", {
        session_ids: ids,
      }),
    enabled: ids.length > 0,
    placeholderData: keepPreviousData,
  });
  return {
    find: (item) =>
      query.data?.rows.find((row) => row.for_session_id === item.sessionId),
    pending: !runs || (ids.length > 0 && query.isPending),
  };
}

// The agent session an item came from, its directory, ticket, branch and PR,
// and whether its terminal can still open or be previewed. An ended session
// whose conversation runs in a newer launch stands for that launch.
function useItemSession() {
  const harnesses = useHarnesses().data;
  const snapshot = useSessionSnapshot();
  const openSession = useOpenSession();
  return (item: InboxItem, conversation?: ItemConversation) => {
    const sessionId =
      conversation?.conversation_action === "open"
        ? conversation.session_id
        : item.sessionId;
    const run: Run | undefined = snapshot.data?.runs.find(
      (r) => r.session_id === sessionId,
    );
    const directory = run && openSession?.directory(run.directory_id);
    const visit = (): TerminalVisit | undefined =>
      run && directory
        ? {
            sessionId: run.session_id,
            kind: "agent",
            directoryId: directory.id,
            directoryName:
              directory.title ||
              directory.path.split("/").filter(Boolean).at(-1) ||
              directory.path,
            path: directory.path,
            name: run.name || agentSessionName(run, harnesses),
            ticket: run.ticket || undefined,
            visitedAt: Date.now(),
          }
        : undefined;
    const entry = visit();
    const open =
      run && !run.closed && entry && openSession
        ? () => openSession.open(visit()!)
        : undefined;
    return {
      name: run ? run.name || agentSessionName(run, harnesses) : null,
      ticket: run?.ticket ?? null,
      links: entry && (
        <SessionHeaderLinks
          entry={entry}
          dashboard={openSession?.dashboard}
          refreshable={false}
        />
      ),
      loading: snapshot.isPending,
      open,
      previewId: open && run ? run.session_id : undefined,
    };
  };
}

function InboxIcon({ size = 18 }: { size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d="M22 12h-6l-2 3h-4l-2-3H2" />
      <path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z" />
    </svg>
  );
}

// The top bar's agent inbox: a count of items waiting on the operator, the inbox
// window, and one toast per newly arrived item.
export function AgentInbox() {
  const health = useHealth();
  const enabled = health.data?.enabled ?? false;
  const attention = useInbox(enabled);
  const [open, setOpen] = useState(false);
  useTopBarPopup(
    "agent-inbox",
    open,
    () => setOpen(false),
    "#agent-inbox-dialog, #open-agent-inbox, .terminal-preview",
  );
  // Following an item's directory link leaves the inbox for that row.
  useEffect(() => {
    const close = () => setOpen(false);
    window.addEventListener(SHOW_DIRECTORY_ROW, close);
    return () => window.removeEventListener(SHOW_DIRECTORY_ROW, close);
  }, []);
  const waiting = attention.data ?? [];
  if (!enabled && waiting.length === 0) return null;
  // Read items stay listed until the agent moves on, but the badge counts unread.
  const unseen = unseenCount(waiting);
  const degraded = !!health.data?.degraded;
  const hint =
    `Inbox: ${unseen} need${unseen === 1 ? "s" : ""} attention` +
    (degraded ? `. ${health.data?.message ?? "Ingestion is degraded."}` : "");
  return (
    <>
      <button
        id="open-agent-inbox"
        type="button"
        className="agent-inbox-button"
        aria-label={hint}
        aria-expanded={open}
        aria-controls={open ? "agent-inbox-dialog" : undefined}
        title="Inbox"
        onClick={() => setOpen((wasOpen) => !wasOpen)}
      >
        <InboxIcon />
        {unseen > 0 && (
          <span
            id="agent-inbox-count"
            className="agent-inbox-count"
            aria-hidden="true"
          >
            {unseen}
          </span>
        )}
        {degraded && (
          <span className="agent-inbox-degraded" aria-hidden="true" />
        )}
      </button>
      {open && (
        <InboxDialog
          attention={waiting}
          loading={attention.isPending}
          loadError={attention.error?.message}
          health={health.data}
          close={() => setOpen(false)}
        />
      )}
      {/* The open inbox shows every item, so its notices step aside. */}
      {enabled && attention.data && !open && (
        <InboxToasts items={attention.data} openInbox={() => setOpen(true)} />
      )}
    </>
  );
}

function HealthNote({ health }: { health?: Health }) {
  if (!health) return null;
  if (!health.enabled)
    return (
      <p id="agent-inbox-health" className="agent-inbox-health muted">
        Agent notifications are off. Open items stay here.
      </p>
    );
  return (
    <p
      id="agent-inbox-health"
      className={`agent-inbox-health ${health.degraded ? "agent-inbox-health-degraded" : ""}`}
      role={health.degraded ? "status" : undefined}
    >
      <span className="agent-inbox-health-dot" aria-hidden="true" />
      {health.degraded
        ? health.message || "Ingestion is degraded."
        : "Receiving agent events"}
      {health.backlog > 0 && ` · ${health.backlog} waiting`}
      {health.quarantined > 0 && ` · ${health.quarantined} rejected`}
    </p>
  );
}

function InboxDialog({
  attention,
  loading,
  loadError,
  health,
  close,
}: {
  attention: InboxItem[];
  loading: boolean;
  loadError?: string;
  health?: Health;
  close: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  // The inbox sits at the window's right edge, so previews open to its left.
  const preview = useTerminalPreview(dialog, "left");
  const conversations = useConversations(attention);
  // The ended conversation whose run settings are being chosen.
  const [resuming, setResuming] = useState<ItemConversation>();
  useEffect(() => {
    const current = dialog.current;
    if (!current?.open) current?.show();
    return () => current?.close();
  }, []);
  return (
    <dialog
      ref={dialog}
      id="agent-inbox-dialog"
      className="agent-inbox-dialog"
      aria-labelledby="agent-inbox-title"
      onCancel={(event) => {
        event.preventDefault();
        close();
      }}
    >
      <div className="dialog-heading agent-inbox-heading">
        <h2 id="agent-inbox-title">Inbox</h2>
        <button
          id="close-agent-inbox"
          type="button"
          className="close-x"
          aria-label="Close inbox"
          title="Close inbox"
          onClick={close}
        >
          ×
        </button>
      </div>
      {resuming && (
        <ResumeItem
          conversation={resuming}
          cancel={() => setResuming(undefined)}
          done={close}
        />
      )}
      {/* Hidden, not unmounted, so History keeps its page while settings show. */}
      <div hidden={!!resuming}>
        <HealthNote health={health} />
        {health?.enabled && <NotificationOptIn id="agent-inbox-notify" />}
        {loadError && (
          <p role="alert" className="error">
            {loadError}
          </p>
        )}
        <section
          className="agent-inbox-section"
          aria-labelledby="agent-inbox-attention-title"
        >
          <h3 id="agent-inbox-attention-title">
            Needs attention
            <span className="agent-inbox-section-count">
              {unseenCount(attention)}
            </span>
          </h3>
          <ul id="agent-inbox-attention" className="agent-inbox-list">
            {byUnreadThenTime(attention).map((item) => (
              <InboxRow
                key={item.id}
                item={item}
                onOpen={close}
                preview={preview}
                conversations={conversations}
                onResume={setResuming}
              />
            ))}
            {!loading && attention.length === 0 && (
              <li className="agent-inbox-empty muted">
                No agent is waiting on you.
              </li>
            )}
          </ul>
        </section>
        <HistorySection
          onOpen={close}
          preview={preview}
          onResume={setResuming}
        />
        <p className="agent-inbox-footnote">
          Opening an item marks it read; it stays in Needs attention until you
          dismiss it or the agent moves on. Each session keeps only its newest
          item. Dismissing sends nothing; approve or deny in the terminal.
          Resume reopens a conversation whose terminal has ended.
        </p>
      </div>
      {preview.element}
    </dialog>
  );
}

// The run settings for resuming an ended conversation. Resuming opens its new
// terminal and closes the inbox.
function ResumeItem({
  conversation,
  cancel,
  done,
}: {
  conversation: ItemConversation;
  cancel: () => void;
  done: () => void;
}) {
  const cache = useQueryClient();
  const harnesses = useHarnesses().data;
  const openSession = useOpenSession();
  const directory = openSession?.directory(conversation.directory_id);
  const [error, setError] = useState("");
  const resume = useMutation({
    mutationFn: (settings: ResumeSettings) =>
      agentAction<Run>("resume_conversation", {
        session_id: conversation.session_id,
        ...settings,
      }),
    onSuccess: (run) => {
      if (!openSession || !directory) return;
      openSession.open({
        kind: "agent",
        sessionId: run.session_id,
        directoryId: directory.id,
        directoryName:
          directory.title ||
          directory.path.split("/").filter(Boolean).at(-1) ||
          directory.path,
        path: directory.path,
        name:
          run.name ||
          conversation.name ||
          harnessLabel(harnesses, conversation.agent || ""),
        ticket: run.ticket || conversation.ticket || undefined,
        visitedAt: Date.now(),
      });
      done();
    },
    onError: (e) =>
      setError(e.message || "Unable to resume this conversation."),
    onSettled: () => {
      void cache.invalidateQueries({ queryKey: ["agent-inbox"] });
      void cache.invalidateQueries({ queryKey: workspaceSessionsKey });
      void cache.invalidateQueries({
        queryKey: ["directory-conversations", conversation.directory_id],
      });
    },
  });
  const blocked = !directory
    ? "This conversation's directory isn't in your workspace."
    : directory.branch != null && conversation.branch !== directory.branch
      ? `Switch to ${conversation.branch} before resuming.`
      : undefined;
  // The form's settings start from the harness's, so it waits for them.
  if (!harnesses) return <p role="status">Loading…</p>;
  return (
    <section className="agent-inbox-section agent-inbox-resume">
      {directory && (
        <p>
          <code>{directory.path}</code>
        </p>
      )}
      <ResumeForm
        id="agent-inbox"
        row={conversation}
        pending={resume.isPending}
        error={error}
        blocked={blocked}
        onCancel={cancel}
        onSubmit={(settings) => {
          setError("");
          resume.mutate(settings);
        }}
      />
    </section>
  );
}

function HistorySection({
  onOpen,
  preview,
  onResume,
}: {
  onOpen: () => void;
  preview: TerminalPreviewControl;
  onResume: (conversation: ItemConversation) => void;
}) {
  const [offset, setOffset] = useState(0);
  const history = useHistory(offset);
  const page = history.data;
  const conversations = useConversations(page?.results ?? []);
  // Dismissing or a smaller total can leave this page past the end.
  useEffect(() => {
    if (page && offset > 0 && offset >= page.count)
      setOffset(Math.max(0, offset - HISTORY_PAGE_SIZE));
  }, [page, offset]);
  return (
    <section
      className="agent-inbox-section"
      aria-labelledby="agent-inbox-history-title"
    >
      <h3 id="agent-inbox-history-title">History</h3>
      {history.error && (
        <p role="alert" className="error">
          {history.error.message}
        </p>
      )}
      <ul id="agent-inbox-history" className="agent-inbox-list">
        {page?.results.map((item) => (
          <InboxRow
            key={item.id}
            item={item}
            onOpen={onOpen}
            preview={preview}
            conversations={conversations}
            onResume={onResume}
            past
          />
        ))}
        {page && page.count === 0 && (
          <li className="agent-inbox-empty muted">Nothing here yet.</li>
        )}
      </ul>
      {page && page.count > HISTORY_PAGE_SIZE && (
        <nav className="agent-inbox-pages" aria-label="History pagination">
          <button
            id="agent-inbox-history-previous"
            type="button"
            className="secondary small"
            aria-busy={history.isFetching}
            disabled={offset === 0 || history.isFetching}
            onClick={() => setOffset(Math.max(0, offset - HISTORY_PAGE_SIZE))}
          >
            Previous
          </button>
          <span aria-live="polite">
            {history.isFetching
              ? "Loading…"
              : `${offset + 1}–${offset + page.results.length} of ${page.count}`}
          </span>
          <button
            id="agent-inbox-history-next"
            type="button"
            className="secondary small"
            aria-busy={history.isFetching}
            disabled={!page.hasMore || history.isFetching}
            onClick={() => setOffset(offset + HISTORY_PAGE_SIZE)}
          >
            Next
          </button>
        </nav>
      )}
    </section>
  );
}

// Why an item is in History.
function historyState(item: InboxItem) {
  if (item.closeReason === "superseded") return "Agent moved on";
  if (item.closeReason) return "Dismissed";
  return "Terminal closed";
}

function itemTitle(item: InboxItem) {
  return TITLES[item.kind] ?? "Waiting for your input";
}

// A click on a card's background opens its item; its own buttons and links
// keep their meaning, and selecting text doesn't open anything.
function cardClick(open: (() => void) | undefined) {
  if (!open) return undefined;
  return (event: React.MouseEvent) => {
    const target = event.target as Element;
    if (target.closest("a, button, input, select, textarea, summary, label"))
      return;
    if (window.getSelection()?.toString()) return;
    open();
  };
}

// Unread items first, then read ones, each newest first by when it happened.
function byUnreadThenTime(items: InboxItem[]) {
  return [...items].sort(
    (a, b) =>
      Number(!!a.seenAt) - Number(!!b.seenAt) ||
      Date.parse(b.occurredAt) - Date.parse(a.occurredAt),
  );
}

function InboxRow({
  item,
  onOpen,
  preview,
  conversations,
  onResume,
  past = false,
}: {
  item: InboxItem;
  onOpen: () => void;
  preview: TerminalPreviewControl;
  conversations: ConversationLookup;
  onResume: (conversation: ItemConversation) => void;
  past?: boolean;
}) {
  const conversation = conversations.find(item);
  const session = useItemSession()(item, conversation);
  const { seen, unread, close } = useInboxActions();
  const [error, setError] = useState("");
  const approval = item.kind === "approval_requested";
  const busy = close.isPending || unread.isPending;
  const openTerminal = () => {
    if (!session.open) return;
    if (!item.seenAt) seen.mutate(item.id);
    session.open();
    onOpen();
  };
  const previewTarget = session.previewId && {
    kind: "agent" as const,
    sessionId: session.previewId,
    open: openTerminal,
  };
  const dismiss = () => {
    setError("");
    close.mutate(item.id, {
      onError: (e) => setError(e.message || "Could not update this item"),
    });
  };
  const markUnread = () => {
    setError("");
    unread.mutate(item.id, {
      onError: (e) => setError(e.message || "Could not update this item"),
    });
  };
  const markRead = () => {
    setError("");
    seen.mutate(item.id, {
      onError: (e) => setError(e.message || "Could not update this item"),
    });
  };
  return (
    <li
      id={`agent-inbox-item-${item.id}`}
      className={[
        "agent-inbox-item",
        approval && !past && "agent-inbox-item-approval",
        past && "agent-inbox-item-past",
        !past && !item.seenAt && "agent-inbox-item-unseen",
        session.open && "agent-inbox-card-openable",
      ]
        .filter(Boolean)
        .join(" ")}
      onClick={cardClick(session.open ? openTerminal : undefined)}
    >
      <div className="agent-inbox-item-main">
        <p className="agent-inbox-item-title">
          <HarnessChip harnessKey={item.harness} />
          <strong>{itemTitle(item)}</strong>
          {item.toolLabel && (
            <code className="agent-inbox-tool">{item.toolLabel}</code>
          )}
        </p>
        {session.links && (
          <div className="agent-inbox-links">{session.links}</div>
        )}
        {/* Who, when and the read chip, with the item's buttons on the right. */}
        <div className="agent-inbox-item-footer">
          <p className="agent-inbox-item-meta">
            {!session.links && session.ticket && (
              <span className="agent-inbox-ticket">
                {session.ticket.identifier}
              </span>
            )}
            {session.name ? (
              <span>{session.name}</span>
            ) : (
              !session.loading && <span>Unknown session</span>
            )}
            <ElapsedTime since={Date.parse(item.occurredAt)} />
            {past ? (
              <span className="agent-inbox-state">{historyState(item)}</span>
            ) : (
              // The chip toggles the item between read and unread.
              <button
                id={`agent-inbox-${item.seenAt ? "unread" : "read"}-${item.id}`}
                type="button"
                className={`agent-inbox-state agent-inbox-state-${item.seenAt ? "read" : "unread"}`}
                data-tooltip={
                  item.seenAt
                    ? "You've seen this. Click to mark it unread."
                    : "New since you last looked. Click to mark it read."
                }
                aria-label={
                  item.seenAt ? "Read. Mark unread" : "Unread. Mark read"
                }
                disabled={busy || seen.isPending}
                onClick={item.seenAt ? markUnread : markRead}
              >
                {item.seenAt ? "Read" : "Unread"}
              </button>
            )}
          </p>
          <div className="agent-inbox-actions">
            {previewTarget && (
              <button
                id={`agent-inbox-preview-${item.id}`}
                type="button"
                className="table-icon-button table-icon-button-small terminal-history-peek"
                aria-label="Preview terminal"
                aria-pressed={
                  preview.showing === `agent:${previewTarget.sessionId}`
                }
                data-tooltip="Preview"
                {...preview.hoverProps(previewTarget)}
                onClick={(event) =>
                  preview.toggle(previewTarget, event.currentTarget)
                }
              >
                <span className="hero-eye size-3.5" aria-hidden="true" />
              </button>
            )}
            {/* The main action, Open, comes last on the right. */}
            {!past && (
              <button
                id={`agent-inbox-dismiss-${item.id}`}
                type="button"
                className="secondary small"
                disabled={busy}
                onClick={dismiss}
              >
                Dismiss
              </button>
            )}
            {session.open ? (
              <button
                id={`agent-inbox-open-${item.id}`}
                type="button"
                title="Open this session's terminal"
                className="small"
                onClick={openTerminal}
              >
                Open
              </button>
            ) : conversation?.conversation_action === "resume" ? (
              <button
                id={`agent-inbox-resume-${item.id}`}
                type="button"
                title="Resume this conversation in a new terminal"
                className="small"
                onClick={() => onResume(conversation)}
              >
                Resume…
              </button>
            ) : (
              !session.loading &&
              !conversations.pending && (
                <span
                  id={`agent-inbox-unavailable-${item.id}`}
                  className="agent-inbox-unavailable"
                  title={
                    conversation &&
                    unavailable[conversation.conversation_action]
                  }
                >
                  Session unavailable
                </span>
              )
            )}
          </div>
        </div>
        {error && (
          <p role="alert" className="error">
            {error}
          </p>
        )}
      </div>
    </li>
  );
}

// One nudge per item that arrives while this page is open. Items already in
// the queue when the page loads are not replayed, and a toast going away leaves
// its inbox item untouched.
function InboxToasts({
  items,
  openInbox,
}: {
  items: InboxItem[];
  openInbox: () => void;
}) {
  const known = useRef<Set<string> | null>(null);
  const [toasts, setToasts] = useState<InboxItem[]>([]);
  useEffect(() => {
    const ids = new Set(items.map((item) => item.id));
    closeBrowserNotices(ids);
    if (known.current === null) {
      known.current = ids;
      return;
    }
    const arrived = items.filter((item) => !known.current!.has(item.id));
    arrived.forEach((item) => known.current!.add(item.id));
    setToasts((current) => [
      ...current.filter((toast) => ids.has(toast.id)),
      ...arrived,
    ]);
  }, [items]);
  const remove = (id: string) =>
    setToasts((current) => current.filter((toast) => toast.id !== id));
  // Opening reminders or the account menu dismisses the toasts, as opening the
  // inbox does.
  useTopBarPopupOpened(() => setToasts([]));
  // A manual popover sits in the top layer, so a toast shows above open modals.
  // Reopening it on each arrival keeps it above a modal opened since.
  const layer = useRef<HTMLDivElement>(null);
  const newest = toasts.at(-1)?.id;
  useEffect(() => {
    const element = layer.current;
    if (!element || !newest) return;
    try {
      if (element.matches(":popover-open")) element.hidePopover();
      element.showPopover();
    } catch {
      /* Without popover support the toasts still render in the page. */
    }
  }, [newest]);
  if (toasts.length === 0) return null;
  return (
    <div
      ref={layer}
      id="agent-inbox-toasts"
      className="agent-inbox-toasts"
      popover="manual"
      aria-live="polite"
    >
      {toasts.slice(-3).map((toast) => (
        <InboxToast
          key={toast.id}
          item={toast}
          dismiss={() => remove(toast.id)}
          openInbox={openInbox}
        />
      ))}
    </div>
  );
}

function InboxToast({
  item,
  dismiss,
  openInbox,
}: {
  item: InboxItem;
  dismiss: () => void;
  openInbox: () => void;
}) {
  const session = useItemSession()(item);
  const harnesses = useHarnesses().data;
  const notice = itemNotice(item, harnesses);
  const { seen, close } = useInboxActions();
  const [error, setError] = useState("");
  const { permission, request } = useNotificationPermission();
  // For a notice that arrives while you're already in that agent's terminal.
  const dismissItem = () => {
    setError("");
    close.mutate(item.id, {
      onSuccess: dismiss,
      onError: (e) => setError(e.message || "Could not dismiss this item"),
    });
  };
  const meta =
    [session.ticket?.identifier, session.name].filter(Boolean).join(" · ") ||
    "Agent session";
  const openItem = () => {
    if (session.open) {
      if (!item.seenAt) seen.mutate(item.id);
      session.open();
    } else openInbox();
  };
  const openRef = useRef(openItem);
  openRef.current = openItem;
  useEffect(() => {
    const timer = window.setTimeout(dismiss, TOAST_MS);
    // Outlives the toast: it stays until clicked or the item leaves the inbox.
    showBrowserNotice(item, notice, meta, () => openRef.current());
    return () => window.clearTimeout(timer);
    // The timer belongs to this toast; a new dismiss callback must not restart it.
  }, []);
  return (
    <div
      id={`agent-inbox-toast-${item.id}`}
      className="agent-inbox-toast agent-inbox-card-openable"
      role="status"
      onClick={cardClick(() => {
        openItem();
        dismiss();
      })}
    >
      {/* Hides the notice; the item stays in the inbox. */}
      <button
        id={`agent-inbox-toast-close-${item.id}`}
        type="button"
        className="agent-inbox-toast-close"
        aria-label="Hide this notice; the item stays in the inbox"
        title="Hide (stays in the inbox)"
        onClick={dismiss}
      >
        ×
      </button>
      <p className="agent-inbox-toast-title">
        {notice}
        {item.toolLabel && (
          <>
            {" "}
            · <code>{item.toolLabel}</code>
          </>
        )}
      </p>
      {session.links && (
        <div className="agent-inbox-links">{session.links}</div>
      )}
      {/* Who, with the notice's buttons on the right; Open comes last. */}
      <div className="agent-inbox-toast-footer">
        <p className="agent-inbox-toast-meta">
          {session.links ? session.name || "Agent session" : meta}
        </p>
        <div className="agent-inbox-toast-actions">
          <button
            id={`agent-inbox-toast-inbox-${item.id}`}
            type="button"
            className="agent-inbox-toast-inbox"
            aria-label="Open the inbox"
            title="Open the inbox"
            onClick={() => {
              openInbox();
              dismiss();
            }}
          >
            <InboxIcon size={16} />
          </button>
          <button
            id={`agent-inbox-toast-dismiss-${item.id}`}
            type="button"
            title="Dismiss this item in the inbox"
            className="secondary small"
            disabled={close.isPending}
            aria-busy={close.isPending}
            onClick={dismissItem}
          >
            Dismiss
          </button>
          {session.open ? (
            <button
              id={`agent-inbox-toast-open-${item.id}`}
              type="button"
              title="Open this session's terminal"
              className="small"
              onClick={() => {
                openItem();
                dismiss();
              }}
            >
              Open
            </button>
          ) : null}
        </div>
      </div>
      {permission === "default" && (
        <button
          id={`agent-inbox-toast-notify-${item.id}`}
          type="button"
          className="agent-inbox-toast-notify"
          onClick={() => void request()}
        >
          Get these as browser notifications
        </button>
      )}
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
    </div>
  );
}
