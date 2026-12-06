import React, { useEffect, useRef, useState } from "react";
import {
  useMutation,
  useQuery,
  useQueryClient,
  type QueryClient,
} from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import type { Run } from "./agent_actions";
import { ElapsedTime } from "./elapsed_time";
import { useOpenSession } from "./terminal_history_menu";
import { agentSessionName } from "./workspace_session_switcher";
import { useSessionSnapshot } from "./workspace_sessions";
import { useTopBarPopup } from "./top_bar_popups";

// One agent event in the inbox. The inbox, not a toast, is the record: an item
// stays until the operator closes it, and closing it never reaches the terminal.
export type InboxItem = {
  id: string;
  eventId: string;
  provider: string;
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
const recentKey = ["agent-inbox", "recent"] as const;
const healthKey = ["agent-inbox", "health"] as const;
// The drainer runs every half second, so new items show within two seconds.
const LIVE_POLL_MS = 1_500;
const TOAST_MS = 20_000;

const providerName = (provider: string) =>
  provider === "claude_code" ? "Claude" : "Codex";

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

// History stays readable after the feature is turned off; only live polling stops.
function useInbox(live: boolean) {
  const interval = live ? LIVE_POLL_MS : 60_000;
  const attention = useQuery({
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
  const recent = useQuery({
    queryKey: recentKey,
    queryFn: () =>
      unwrap(
        rpc.listRecentAgentNotifications({
          headers: headers(),
          fields: [...FIELDS],
        }),
      ) as Promise<InboxItem[]>,
    refetchInterval: interval,
    staleTime: 0,
  });
  return { attention, recent };
}

function replaceItem(cache: QueryClient, item: InboxItem) {
  for (const key of [attentionKey, recentKey])
    cache.setQueryData<InboxItem[]>(key, (items) =>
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
  const close = useMutation({
    mutationFn: ({
      id,
      reason,
    }: {
      id: string;
      reason: "handled" | "dismissed";
    }) =>
      unwrap(
        rpc.closeAgentNotification({
          headers: headers(),
          identity: id,
          input: { reason },
          fields: [...FIELDS],
        }),
      ) as Promise<InboxItem>,
    onSettled: refresh,
  });
  return { seen, close };
}

// The agent session an item came from, and whether its terminal can still open.
function useItemSession() {
  const snapshot = useSessionSnapshot();
  const openSession = useOpenSession();
  return (item: InboxItem) => {
    const run: Run | undefined = snapshot.data?.runs.find(
      (r) => r.session_id === item.sessionId,
    );
    const directory = run && openSession?.directory(run.directory_id);
    const open =
      run && !run.closed && directory && openSession
        ? () =>
            openSession.open({
              sessionId: run.session_id,
              kind: "agent",
              directoryId: directory.id,
              directoryName:
                directory.title ||
                directory.path.split("/").filter(Boolean).at(-1) ||
                directory.path,
              path: directory.path,
              name: run.name || agentSessionName(run),
              ticket: run.ticket || undefined,
              visitedAt: Date.now(),
            })
        : undefined;
    return {
      name: run ? run.name || agentSessionName(run) : null,
      ticket: run?.ticket ?? null,
      loading: snapshot.isPending,
      open,
    };
  };
}

function InboxIcon() {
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
    >
      <path d="M22 12h-6l-2 3h-4l-2-3H2" />
      <path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z" />
    </svg>
  );
}

// The top bar's agent inbox: a count of approvals needing attention, the inbox
// window, and one toast per newly arrived approval.
export function AgentInbox() {
  const health = useHealth();
  const enabled = health.data?.enabled ?? false;
  const { attention, recent } = useInbox(enabled);
  const [open, setOpen] = useState(false);
  useTopBarPopup("agent-inbox", open, () => setOpen(false));
  const waiting = attention.data ?? [];
  const hasHistory = waiting.length > 0 || (recent.data?.length ?? 0) > 0;
  if (!enabled && !hasHistory) return null;
  const degraded = !!health.data?.degraded;
  const hint =
    `Agent inbox: ${waiting.length} need${waiting.length === 1 ? "s" : ""} attention` +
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
        title="Agent inbox"
        onClick={() => setOpen((wasOpen) => !wasOpen)}
      >
        <InboxIcon />
        {waiting.length > 0 && (
          <span
            id="agent-inbox-count"
            className="agent-inbox-count"
            aria-hidden="true"
          >
            {waiting.length}
          </span>
        )}
        {degraded && (
          <span className="agent-inbox-degraded" aria-hidden="true" />
        )}
      </button>
      {open && (
        <InboxDialog
          attention={waiting}
          recent={recent.data ?? []}
          loading={attention.isPending || recent.isPending}
          loadError={attention.error?.message || recent.error?.message}
          health={health.data}
          close={() => setOpen(false)}
        />
      )}
      {enabled && attention.data && (
        <ApprovalToasts
          items={attention.data}
          openInbox={() => setOpen(true)}
        />
      )}
    </>
  );
}

function HealthNote({ health }: { health?: Health }) {
  if (!health) return null;
  if (!health.enabled)
    return (
      <p id="agent-inbox-health" className="agent-inbox-health muted">
        Agent notifications are off. History stays here.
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
  recent,
  loading,
  loadError,
  health,
  close,
}: {
  attention: InboxItem[];
  recent: InboxItem[];
  loading: boolean;
  loadError?: string;
  health?: Health;
  close: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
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
        <h2 id="agent-inbox-title">Agent inbox</h2>
        <button
          id="close-agent-inbox"
          type="button"
          className="secondary"
          aria-label="Close agent inbox"
          title="Close agent inbox"
          onClick={close}
        >
          ×
        </button>
      </div>
      <HealthNote health={health} />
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
          <span className="agent-inbox-section-count">{attention.length}</span>
        </h3>
        <ul id="agent-inbox-attention" className="agent-inbox-list">
          {attention.map((item) => (
            <InboxRow key={item.id} item={item} onOpen={close} />
          ))}
          {!loading && attention.length === 0 && (
            <li className="agent-inbox-empty muted">No approvals waiting.</li>
          )}
        </ul>
      </section>
      <section
        className="agent-inbox-section"
        aria-labelledby="agent-inbox-recent-title"
      >
        <h3 id="agent-inbox-recent-title">Recent activity</h3>
        <ul id="agent-inbox-recent" className="agent-inbox-list">
          {recent.map((item) => (
            <InboxRow key={item.id} item={item} onOpen={close} />
          ))}
          {!loading && recent.length === 0 && (
            <li className="agent-inbox-empty muted">No recent activity.</li>
          )}
        </ul>
      </section>
      <p className="agent-inbox-footnote">
        Closing an item only clears it here. Approve or deny in the terminal.
      </p>
    </dialog>
  );
}

function itemTitle(item: InboxItem) {
  return item.kind === "approval_requested"
    ? "Tool approval requested"
    : "Response finished";
}

function InboxRow({ item, onOpen }: { item: InboxItem; onOpen: () => void }) {
  const session = useItemSession()(item);
  const { seen, close } = useInboxActions();
  const [error, setError] = useState("");
  const approval = item.kind === "approval_requested";
  const busy = close.isPending;
  const openTerminal = () => {
    if (!session.open) return;
    if (!item.seenAt) seen.mutate(item.id);
    session.open();
    onOpen();
  };
  const closeItem = (reason: "handled" | "dismissed") => {
    setError("");
    close.mutate(
      { id: item.id, reason },
      { onError: (e) => setError(e.message || "Could not update this item") },
    );
  };
  return (
    <li
      id={`agent-inbox-item-${item.id}`}
      className={[
        "agent-inbox-item",
        approval && !item.closedAt && "agent-inbox-item-approval",
        item.closedAt && "agent-inbox-item-closed",
        !item.seenAt && !item.closedAt && "agent-inbox-item-unseen",
      ]
        .filter(Boolean)
        .join(" ")}
    >
      <div className="agent-inbox-item-main">
        <p className="agent-inbox-item-title">
          <span
            className={`agent-inbox-provider agent-inbox-provider-${item.provider}`}
          >
            {providerName(item.provider)}
          </span>
          <strong>{itemTitle(item)}</strong>
          {item.toolLabel && (
            <code className="agent-inbox-tool">{item.toolLabel}</code>
          )}
        </p>
        <p className="agent-inbox-item-meta">
          {session.ticket && (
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
          {item.closedAt ? (
            <span className="agent-inbox-state">
              {item.closeReason === "handled" ? "Handled" : "Dismissed"}
            </span>
          ) : (
            item.seenAt && <span className="agent-inbox-state">Seen</span>
          )}
        </p>
        {error && (
          <p role="alert" className="error">
            {error}
          </p>
        )}
      </div>
      {!item.closedAt && (
        <div className="agent-inbox-actions">
          {session.open ? (
            <button
              id={`agent-inbox-open-${item.id}`}
              type="button"
              className="small"
              onClick={openTerminal}
            >
              Open terminal
            </button>
          ) : (
            !session.loading && (
              <span
                id={`agent-inbox-unavailable-${item.id}`}
                className="agent-inbox-unavailable"
              >
                Session unavailable
              </span>
            )
          )}
          {approval && (
            <button
              id={`agent-inbox-handled-${item.id}`}
              type="button"
              className="secondary small"
              disabled={busy}
              onClick={() => closeItem("handled")}
            >
              Handled
            </button>
          )}
          <button
            id={`agent-inbox-dismiss-${item.id}`}
            type="button"
            className="secondary small"
            disabled={busy}
            onClick={() => closeItem("dismissed")}
          >
            Dismiss
          </button>
        </div>
      )}
    </li>
  );
}

// One nudge per approval that arrives while this page is open. Items already in
// the queue when the page loads are not replayed, and a toast going away leaves
// its inbox item untouched.
function ApprovalToasts({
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
        <ApprovalToast
          key={toast.id}
          item={toast}
          dismiss={() => remove(toast.id)}
          openInbox={openInbox}
        />
      ))}
    </div>
  );
}

function ApprovalToast({
  item,
  dismiss,
  openInbox,
}: {
  item: InboxItem;
  dismiss: () => void;
  openInbox: () => void;
}) {
  const session = useItemSession()(item);
  const { seen } = useInboxActions();
  useEffect(() => {
    const timer = window.setTimeout(dismiss, TOAST_MS);
    return () => window.clearTimeout(timer);
    // The timer belongs to this toast; a new dismiss callback must not restart it.
  }, []);
  return (
    <div
      id={`agent-inbox-toast-${item.id}`}
      className="agent-inbox-toast"
      role="status"
    >
      <div className="agent-inbox-toast-body">
        <p className="agent-inbox-toast-title">
          {providerName(item.provider)} is asking for approval
          {item.toolLabel && (
            <>
              {" "}
              · <code>{item.toolLabel}</code>
            </>
          )}
        </p>
        <p className="agent-inbox-toast-meta">
          {[session.ticket?.identifier, session.name]
            .filter(Boolean)
            .join(" · ") || "Agent session"}
        </p>
      </div>
      <div className="agent-inbox-toast-actions">
        {session.open ? (
          <button
            id={`agent-inbox-toast-open-${item.id}`}
            type="button"
            className="small"
            onClick={() => {
              if (!item.seenAt) seen.mutate(item.id);
              session.open?.();
              dismiss();
            }}
          >
            Open terminal
          </button>
        ) : (
          <button
            id={`agent-inbox-toast-inbox-${item.id}`}
            type="button"
            className="small"
            onClick={() => {
              openInbox();
              dismiss();
            }}
          >
            View inbox
          </button>
        )}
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
      </div>
    </div>
  );
}
