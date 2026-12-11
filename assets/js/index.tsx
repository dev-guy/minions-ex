import {
  WorkspaceChoiceFilter,
  WorkspaceFilterClear,
  WorkspaceSearchFilter,
  type WorkspaceFilterProps,
} from "./choice_filter";
import { TicketWorkspace } from "./ticket_workspace";
import { appName } from "./app_name";
import { scrollToWorkspaceCheckout } from "./workspace_scroll";
import { statusLabels } from "./work_item_status";
import { RowCount } from "./row_count";
import { ScanRootPicker } from "./scan_root_picker";
import {
  SessionNavButton,
  RecentSessionLinks,
  SESSIONS_NAV_HINT,
  TerminalHistoryMenu,
  TerminalHistoryProvider,
} from "./terminal_history_menu";
import {
  closeSessionPanels,
  sessionReturnPath,
  useSessionPanelOpen,
} from "./session_panel";
import {
  useSessionSnapshot,
  hasActiveSessions,
  workspaceSessionsKey,
} from "./workspace_sessions";
import React, { useEffect, useLayoutEffect, useRef, useState } from "react";
import { IconButton } from "./icon_button";
import { createRoot } from "react-dom/client";
import { setIdleTimeoutMinutes, startIdleLogout } from "./idle_logout";
import {
  SessionSettings,
  formatMinutes,
  idleTimeoutOptions,
  idleTimeoutWarning,
} from "./session_settings";
import { ElapsedTime } from "./elapsed_time";
import {
  compareColumns,
  compareCheckouts,
  ticketSortKey,
  toggleCheckoutSort,
  type ColumnSort,
  type CheckoutSort,
  type SortKey,
} from "./checkout_sort";
import { AgentActions } from "./agent_actions";
import { TmuxSessions } from "./tmux_sessions";
import { BranchName } from "./branch_name";
import { githubRepositoryUrl } from "./github_links";
import { IconLabeled, LinkIcon } from "./link_icons";
import {
  CopyIconButton,
  CheckoutPath,
  CHECKOUTS_ROW_HINT,
  SHOW_CHECKOUT_ROW,
  WORKSPACE_ROW_HINT,
  openCheckoutRow,
} from "./checkout_path";
import { PromptSettings } from "./prompt_settings";
import { SkillSettings } from "./skill_settings";
import { useSkillDefinitions } from "./skills";
import { DocumentsView } from "./documents";
import { PlansView } from "./plans";
import {
  LinearTicketSearch,
  LinearTicketLink,
  useLinearTicketSearch,
} from "./linear_ticket_search";
import { ReminderAlerts, RemindersButton } from "./reminders";
import { AgentInbox } from "./agent_inbox";
import { TerminalSettings } from "./terminal_settings";
import { RefreshSettings, useRefreshSettings } from "./refresh_settings";
import { AgentProfileSettings } from "./agent_profiles";
import { HarnessSettings } from "./harness_settings";
import { ReviewCheckAgent } from "./review_check_agent";
import {
  GithubIdentitySelect,
  RepositoryIdentities,
} from "./github_identities";
import { TmuxSettings } from "./tmux_settings";
import { PullRequestLink } from "./pull_request_link";
import { TicketLink } from "./ticket_link";
import { BrandMark } from "./brand_mark";
import {
  WorkspaceContextHeader,
  type WorkspaceContext,
} from "./workspace_context";
import { TableScroll } from "./table_scroll";
import { CommentViewer, CheckoutCommentCell } from "./rich_comment";
import { JumpToFilters } from "./jump_to_filters";
import { FilterCountChip } from "./filter_count_chip";
import { useTopBarPopup } from "./top_bar_popups";
import { HOVER_DELAY_MS } from "./terminal_preview";
import {
  DEFAULT_SETTINGS_TAB,
  checkoutRowPath,
  parseSessionPath,
  redirectLegacyLocation,
  ticketRowPath,
  SHOW_NOTICE,
  followLink,
  modifiedClick,
  navigate,
  parseRoute,
  routePath,
  useLocationPath,
  type CheckoutsTab,
  type Route,
  type TicketsTab,
  type View,
} from "./routes";
import { formatDate, formatDateTime } from "./dates";
// Loaded on first open, so Markdown rendering stays out of the main bundle.
const UserGuide = React.lazy(() => import("./user_guide"));
const TicketDescription = React.lazy(() => import("./ticket_description"));
import {
  QueryClient,
  QueryClientProvider,
  keepPreviousData,
  useQuery,
  useQueryClient,
  useMutation,
  useIsMutating,
} from "@tanstack/react-query";
import {
  rpc,
  headers,
  unwrap,
  loadDashboard,
  type Dashboard,
  type Ticket,
  type WorkItem,
  type ReviewSubject,
  reviewSubject,
} from "./api";

// Longer ticket names in the tickets table end in an ellipsis.
const TICKET_NAME_MAX_LENGTH = 100;

const priorities = [
  { value: 0, label: "No priority" },
  { value: 1, label: "P1 · Urgent" },
  { value: 2, label: "P2 · High" },
  { value: 3, label: "P3 · Medium" },
  { value: 4, label: "P4 · Low" },
];
const labels = statusLabels;
const historyStatusLabel = (status?: string | null) =>
  status === "waiting_for_approval"
    ? "Waiting for approval (removed)"
    : labels[status || ""] || status;
const date = (value?: string | null) =>
  value ? formatDateTime(value) : "Not synced yet";
function Badge({
  children,
  tone = "neutral",
  className = "",
  ...props
}: React.ComponentPropsWithoutRef<"span"> & {
  tone?: string;
}) {
  return (
    <span {...props} className={`badge badge-${tone} ${className}`}>
      {children}
    </span>
  );
}
function External({
  href,
  children,
}: {
  href?: string | null;
  children: React.ReactNode;
}) {
  return href?.startsWith("https://") ? (
    <a href={href} target="_blank" rel="noreferrer">
      {children} ↗
    </a>
  ) : (
    <span>{children}</span>
  );
}
function Copy({
  text,
  iconOnly = false,
  label = "Copy text",
  id,
}: {
  text: string;
  iconOnly?: boolean;
  label?: string;
  id?: string;
}) {
  const [state, setState] = useState("Copy");
  return (
    <button
      type="button"
      id={id}
      className={`quiet small${iconOnly ? " pr-copy-button" : ""}`}
      aria-label={label}
      title={state === "Copy" ? label : state}
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(text);
          setState("Copied");
        } catch {
          setState("Select and copy");
        }
      }}
    >
      {iconOnly ? (
        <>
          <svg
            width="16"
            height="16"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.8"
            aria-hidden="true"
          >
            <rect x="8" y="8" width="12" height="13" rx="2" />
            <path d="M16 8V5a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h3" />
          </svg>
          <span className="pr-copy-status" role="status">
            {state === "Copy" ? "" : state}
          </span>
        </>
      ) : (
        state
      )}
    </button>
  );
}
// Once the remote branch is deleted, its commits count as on no remote branch
// even when they merged, so the count no longer means unpushed work.
function unpushedCommits(checkout: Dashboard["checkouts"][number]) {
  return checkout.upstreamGone ? 0 : checkout.localCommits;
}
// Sort rank for the Git status column; null for checkouts with no Git status.
function gitStatusRank(checkout: Dashboard["checkouts"][number]) {
  return checkout.available && checkout.repositoryId
    ? (unpushedCommits(checkout) > 0 || checkout.upstreamGone ? 1 : 0) +
        (checkout.dirty ? 2 : 0)
    : null;
}
// Whether a checkout matches any of a comma-separated list of
// gitStatusFilterOptions values; "" matches all. Unknown values are ignored.
function matchesGitFilter(
  checkout: Dashboard["checkouts"][number],
  filter: string,
) {
  const chosen = knownGitFilter(filter).split(",").filter(Boolean);
  if (!chosen.length) return true;
  // Unavailable checkouts and plain folders have no Git status to match.
  if (!checkout.available || !checkout.repositoryId) return false;
  return chosen.some((value) => {
    if (value === "uncommitted") return checkout.dirty;
    if (value === "local") return unpushedCommits(checkout) > 0;
    if (value === "gone") return checkout.upstreamGone;
    return (
      !checkout.dirty && !unpushedCommits(checkout) && !checkout.upstreamGone
    );
  });
}
// A saved git status filter without the values that are no longer choices.
function knownGitFilter(filter: string) {
  return filter
    .split(",")
    .filter((value) =>
      gitStatusFilterOptions.some((option) => option.value === value),
    )
    .join(",");
}
function GitStatus({ checkout }: { checkout: Dashboard["checkouts"][number] }) {
  if (!checkout.available) return <span className="muted">Unavailable</span>;
  if (!checkout.repositoryId) return <span className="muted">No Git</span>;
  const localCommits = unpushedCommits(checkout);
  if (!checkout.dirty && !localCommits && !checkout.upstreamGone)
    return <Badge tone="green">Clean</Badge>;
  return (
    <div className="stack-tight">
      {checkout.dirty && <Badge tone="red">Uncommitted changes</Badge>}
      {checkout.upstreamGone && (
        <Badge
          tone="neutral"
          title="This branch's remote branch was deleted, usually after its PR merged"
        >
          Remote branch deleted
        </Badge>
      )}
      {localCommits > 0 && (
        <Badge
          tone="amber"
          title={`${checkout.localCommits} commit${checkout.localCommits === 1 ? "" : "s"} not on any remote branch`}
        >
          Local commits · {checkout.localCommits}
        </Badge>
      )}
    </div>
  );
}
type PullRequestSortKey =
  | "number"
  | "title"
  | "checkout"
  | "branch"
  | "gitStatus"
  | "status"
  | "ticket"
  | "repository"
  | "approval"
  | "checks"
  | "conflicts";
type TicketSortKey =
  | "identifier"
  | "archived"
  | "title"
  | "checkout"
  | "linear_status"
  | "assignee"
  | "cycle"
  | "linear_created_at";
function checkoutPrApproved(checkout: Dashboard["checkouts"][number]) {
  return (
    !!checkout.prUrl &&
    !checkout.prError &&
    !!checkout.prApprovalSyncedAt &&
    (checkout.prReviewDecision === "APPROVED" ||
      (!checkout.prReviewDecision && checkout.prApprovals.length > 0))
  );
}

// The approval state shown in the Approvals column, or null without a synced PR.
function checkoutApprovalState(
  checkout: Dashboard["checkouts"][number],
): "approved" | "changes" | "awaiting" | "none" | null {
  if (checkout.prError || !checkout.prUrl || !checkout.prApprovalSyncedAt)
    return null;
  if (checkoutPrApproved(checkout)) return "approved";
  if (checkout.prReviewDecision === "CHANGES_REQUESTED") return "changes";
  if (checkout.prReviewDecision === "REVIEW_REQUIRED") return "awaiting";
  return "none";
}

function PRApproval({
  checkout,
  reviewCheck,
}: {
  checkout: Dashboard["checkouts"][number];
  reviewCheck?: ReviewSubject;
}) {
  if (checkout.prError)
    return <span className="muted">Review status unavailable</span>;
  if (!checkout.prUrl) return <span className="muted">No PR</span>;
  if (!checkout.prApprovalSyncedAt)
    return <span className="muted">Not synced yet</span>;
  const decision = checkout.prReviewDecision;
  const state = checkoutApprovalState(checkout);
  const tone =
    state === "approved"
      ? "clear"
      : state === "changes"
        ? "blocked"
        : "unknown";
  const label =
    state === "approved"
      ? "Approved"
      : state === "changes"
        ? "Changes requested"
        : state === "awaiting"
          ? "Awaiting approval"
          : "Not approved";
  return (
    <div className="stack-tight" id={`pr-approval-${checkout.id}`}>
      <span
        className={`review-indicator review-indicator-${tone}`}
        title={`GitHub reviews checked ${date(checkout.prApprovalSyncedAt)}`}
      >
        {label}
      </span>
      {decision === "CHANGES_REQUESTED" &&
        reviewCheck?.reviewCheckActionable === false && (
          <small className="review-reconciliation-summary">
            Reassess PR recommended
          </small>
        )}
    </div>
  );
}
function reviewSnapshotStale(
  item: ReviewSubject,
  prUrl?: string | null,
  headSha?: string | null,
) {
  return (
    !!item.reviewCheckText &&
    (!prUrl ||
      item.reviewCheckPrUrl?.toLowerCase() !== prUrl.toLowerCase() ||
      !!(headSha && item.reviewCheckHeadSha !== headSha))
  );
}

function prStatusLabel(state?: string | null, draft?: boolean | null) {
  return state === "MERGED"
    ? "Merged"
    : state === "CLOSED"
      ? "Closed"
      : state === "OPEN" && typeof draft === "boolean"
        ? draft
          ? "Draft"
          : "Open"
        : "Unknown";
}
// The PR status column's label, or "No PR" when the checkout has none.
function checkoutPrStatus(
  dir: Dashboard["checkouts"][number],
  pr?: Dashboard["prs"][number],
) {
  if (!dir.prUrl && !pr?.url) return "No PR";
  return dir.prUrl
    ? prStatusLabel(dir.prError ? null : dir.prState, dir.prDraft)
    : prStatusLabel(pr?.error ? null : pr?.state, pr?.draft);
}
// The PR status filter's choices. Approved narrows Open and Draft to PRs
// GitHub reports as approved.
const prStatusFilterOptions = [
  "Open",
  "Draft",
  "Approved",
  "Merged",
  "Closed",
  "Unknown",
  "No PR",
].map((label) => ({
  value: label,
  label,
  title:
    label === "Approved"
      ? "Show open PRs that are approved"
      : label === "No PR"
        ? "Show checkouts without a PR"
        : `Show ${label.toLowerCase()} PRs`,
}));
function matchesPrStatusFilter(
  dir: Dashboard["checkouts"][number],
  status: string,
  filter: string,
) {
  if (!filter) return true;
  if (filter === "Approved")
    return (status === "Open" || status === "Draft") && checkoutPrApproved(dir);
  return status === filter;
}
function PRStatus({
  state,
  draft,
}: {
  state?: string | null;
  draft?: boolean | null;
}) {
  const label = prStatusLabel(state, draft);
  const tone = label === "Merged" || label === "Open" ? "clear" : "unknown";
  return (
    <span className={`review-indicator review-indicator-${tone}`}>{label}</span>
  );
}

function MergeConflicts({
  item,
  prUrl,
  headSha,
  prState,
}: {
  item?: ReviewSubject;
  prUrl?: string | null;
  headSha?: string | null;
  prState?: string | null;
}) {
  if (prState === "MERGED")
    return <span className="muted">Not applicable. PR is merged.</span>;

  const value = item?.reviewCheckHasMergeConflicts;
  const known = typeof value === "boolean";
  const previous = checksSnapshotPrevious(item, prUrl, headSha);
  const current = hasMergeConflicts(item, prUrl, headSha, prState) !== null;
  const tone = !current ? "unknown" : value ? "blocked" : "clear";
  return (
    <div
      className="stack-tight"
      id={item ? `merge-conflicts-${item.id}` : undefined}
      title={
        item?.prHealthCheckedAt
          ? `GitHub snapshot checked ${date(item.prHealthCheckedAt)}`
          : "Merge conflicts have not been checked by GitHub."
      }
    >
      <span className={`review-indicator review-indicator-${tone}`}>
        {current && value && <span aria-hidden="true">⚑</span>}
        {current ? (value ? "Yes" : "No") : "Unknown"}
      </span>
      {known && previous && (
        <small className="muted">Previous check: {value ? "Yes" : "No"}</small>
      )}
    </div>
  );
}

// True or false from a current snapshot of an unmerged PR; null otherwise.
function hasMergeConflicts(
  item: ReviewSubject | undefined,
  prUrl?: string | null,
  headSha?: string | null,
  prState?: string | null,
) {
  const value = item?.reviewCheckHasMergeConflicts;
  return prState !== "MERGED" &&
    typeof value === "boolean" &&
    !checksSnapshotPrevious(item, prUrl, headSha)
    ? value
    : null;
}
// Whether the PR health snapshot is for this PR and head commit.
function checksSnapshotPrevious(
  item: ReviewSubject | undefined,
  prUrl?: string | null,
  headSha?: string | null,
) {
  return (
    !!item &&
    (!item.prHealthCheckedAt ||
      (!!prUrl && item.prHealthPrUrl?.toLowerCase() !== prUrl.toLowerCase()) ||
      (!!headSha && item.prHealthHeadSha !== headSha))
  );
}
// True or false from a current snapshot; null when pending or unknown.
function checksPassed(
  item: ReviewSubject | undefined,
  prUrl?: string | null,
  headSha?: string | null,
) {
  const value = item?.reviewCheckChecksPassed;
  return typeof value === "boolean" &&
    !checksSnapshotPrevious(item, prUrl, headSha)
    ? value
    : null;
}
function ChecksPassed({
  item,
  prUrl,
  headSha,
}: {
  item?: ReviewSubject;
  prUrl?: string | null;
  headSha?: string | null;
}) {
  const value = item?.reviewCheckChecksPassed;
  const known = typeof value === "boolean";
  const previous = checksSnapshotPrevious(item, prUrl, headSha);
  const current = checksPassed(item, prUrl, headSha) !== null;
  const tone = !current ? "unknown" : value ? "clear" : "blocked";

  return (
    <div
      className="stack-tight"
      id={item ? `checks-passed-${item.id}` : undefined}
      title={
        item?.prHealthCheckedAt
          ? `PR health snapshot checked ${date(item.prHealthCheckedAt)}`
          : "Checks have not been assessed."
      }
    >
      <span
        className={`review-indicator review-indicator-${tone}`}
        title={item?.reviewCheckFailedChecks?.join(", ")}
      >
        {current && !value && <span aria-hidden="true">⚑</span>}
        {current ? (value ? "Yes" : "No") : "Pending or unknown"}
      </span>
      {current && !value && !!item?.reviewCheckFailedChecks?.length && (
        <ul
          id={`failed-checks-${item.id}`}
          className="list-none space-y-1 p-0 text-xs break-words"
          aria-label="Failed checks"
        >
          {item.reviewCheckFailedChecks.map((name, index) => (
            <li key={index}>{name}</li>
          ))}
        </ul>
      )}
      {known && previous && (
        <small className="muted">Previous check: {value ? "Yes" : "No"}</small>
      )}
    </div>
  );
}

function ApprovedBy({
  checkout,
}: {
  checkout: Dashboard["checkouts"][number];
}) {
  if (checkout.prError)
    return <span className="muted">Approvals unavailable</span>;
  if (!checkout.prUrl) return <span className="muted">No PR</span>;
  if (!checkout.prApprovalSyncedAt)
    return <span className="muted">Not synced yet</span>;

  const approvals = checkout.prApprovals as {
    login: string;
    approved_at: string | null;
  }[];

  return (
    <div
      className="stack-tight"
      id={`approved-by-${checkout.id}`}
      title={`GitHub approvals checked ${date(checkout.prApprovalSyncedAt)}`}
    >
      {approvals.length === 0 ? (
        <span className="muted">No current approvals</span>
      ) : (
        <ul className="confirmed-reviewers">
          {approvals.map((approval) => (
            <li key={approval.login.toLowerCase()}>
              <External
                href={
                  approval.login === "Deleted user"
                    ? null
                    : `https://github.com/${encodeURIComponent(approval.login)}`
                }
              >
                {approval.login}
              </External>
              <small className="muted">
                {approval.approved_at ? (
                  <time dateTime={approval.approved_at}>
                    {date(approval.approved_at)}
                  </time>
                ) : (
                  "Date unavailable"
                )}
              </small>
            </li>
          ))}
        </ul>
      )}
      <small className="muted">
        GitHub · <ElapsedTime since={Date.parse(checkout.prApprovalSyncedAt)} />
      </small>
    </div>
  );
}

function FailedChecksReport({ item }: { item: ReviewSubject }) {
  return (
    <div className="stack-tight">
      <strong>
        Checks:{" "}
        {item.reviewCheckChecksPassed == null
          ? "Pending or unknown"
          : item.reviewCheckChecksPassed
            ? "No failed checks"
            : "Failed"}
      </strong>
      {!!item.reviewCheckFailedChecks?.length && (
        <ul>
          {item.reviewCheckFailedChecks.map((name, index) => (
            <li key={index}>{name}</li>
          ))}
        </ul>
      )}
    </div>
  );
}

function FullReviewReport({
  item,
  context,
  close,
}: {
  item: ReviewSubject;
  context: WorkspaceContext;
  close: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    if (!dialog.current?.open) dialog.current?.showModal();
  }, []);
  return (
    <dialog
      ref={dialog}
      className="review-report-dialog"
      aria-labelledby="full-review-title"
      onClose={close}
    >
      <header className="agent-heading">
        <div>
          <h2 id="full-review-title">PR Health</h2>
          <WorkspaceContextHeader
            {...context}
            prUrl={item.reviewCheckPrUrl || context.prUrl}
          />
        </div>
        <div className="pr-link-actions">
          <Copy
            id={`copy-full-review-report-${item.id}`}
            text={item.reviewCheckText || ""}
            label="Copy report text"
          />
          <button
            type="button"
            className="close-x"
            autoFocus
            onClick={() => dialog.current?.close()}
            aria-label="Close report"
            title="Close report"
          >
            ×
          </button>
        </div>
      </header>
      {item.reviewCheckedAt && (
        <p className="muted">Checked {date(item.reviewCheckedAt)}</p>
      )}
      <pre className="full-review-report">{item.reviewCheckText}</pre>
      <FailedChecksReport item={item} />
    </dialog>
  );
}

// The PR assessment indicator tone; "attention" is shown with a flag.
function reviewAnalysisTone(
  item: ReviewSubject,
  prUrl?: string | null,
  headSha?: string | null,
  reviewDecision?: string | null,
) {
  const running =
    item.reviewCheckStatus === "running" &&
    !!item.reviewCheckStartedAt &&
    Date.now() - Date.parse(item.reviewCheckStartedAt) < 20 * 60_000;
  const stale = reviewSnapshotStale(item, prUrl, headSha);
  const current = item.reviewCheckStatus === "complete" && !stale;
  const assessed = typeof item.reviewCheckActionable === "boolean";
  const recommendRecheck =
    !running &&
    reviewDecision === "CHANGES_REQUESTED" &&
    item.reviewCheckActionable !== true;
  const conflictingAssessment = recommendRecheck && current && assessed;
  const tone = conflictingAssessment
    ? "attention"
    : !current || !assessed
      ? "unknown"
      : item.reviewCheckActionable
        ? "attention"
        : "clear";
  return {
    running,
    stale,
    assessed,
    recommendRecheck,
    conflictingAssessment,
    tone,
  };
}

function ReviewAnalysis({
  item,
  context,
  prUrl,
  headSha,
  reviewDecision,
}: {
  item: ReviewSubject;
  context: WorkspaceContext;
  prUrl?: string | null;
  headSha?: string | null;
  reviewDecision?: string | null;
}) {
  const [showFullReport, setShowFullReport] = useState(false);
  // Resting on the eye opens the report, as resting on a terminal's eye
  // previews it; clicking opens it at once.
  const hoverTimer = useRef<number | undefined>(undefined);
  const cancelHover = () => window.clearTimeout(hoverTimer.current);
  useEffect(() => cancelHover, []);
  const {
    running,
    stale,
    assessed,
    recommendRecheck,
    conflictingAssessment,
    tone,
  } = reviewAnalysisTone(item, prUrl, headSha, reviewDecision);
  const label = running
    ? "Checking…"
    : item.reviewCheckStatus === "failed"
      ? "Check failed"
      : stale
        ? "Out of date"
        : !item.reviewCheckText
          ? "Not checked"
          : !assessed
            ? "Recheck needed"
            : item.reviewCheckActionable
              ? "Needs attention"
              : conflictingAssessment
                ? "Re-evaluation recommended"
                : "All accounted for";
  return (
    <div className="stack-tight review-check" id={`review-analysis-${item.id}`}>
      <span className={`review-indicator review-indicator-${tone}`}>
        <span aria-hidden="true">{tone === "attention" ? "⚑" : "●"}</span>
        {label}
      </span>
      {conflictingAssessment && (
        <small className="muted">Last assessment: all accounted for</small>
      )}
      {recommendRecheck && (
        <p
          className="review-reconciliation"
          id={`review-recommendation-${item.id}`}
        >
          GitHub still requests changes. Reassess PR to confirm whether
          follow-up or re-review is needed.
        </p>
      )}
      {item.reviewCheckText && (
        <>
          <div className="pr-link-actions">
            <button
              type="button"
              id={`full-review-report-${item.id}`}
              className="quiet small pr-copy-button"
              aria-label="View full report"
              title="View full report"
              onPointerEnter={() => {
                cancelHover();
                hoverTimer.current = window.setTimeout(
                  () => setShowFullReport(true),
                  HOVER_DELAY_MS,
                );
              }}
              onPointerLeave={cancelHover}
              onClick={() => {
                cancelHover();
                setShowFullReport(true);
              }}
            >
              <svg
                width="18"
                height="18"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.8"
                aria-hidden="true"
              >
                <path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12Z" />
                <circle cx="12" cy="12" r="3" />
              </svg>
            </button>
            <Copy
              id={`copy-review-report-${item.id}`}
              text={item.reviewCheckText}
              iconOnly
              label="Copy report text"
            />
          </div>
          {showFullReport && (
            <FullReviewReport
              item={item}
              context={context}
              close={() => setShowFullReport(false)}
            />
          )}
        </>
      )}
    </div>
  );
}

function AgentOutputDialog({
  item,
  context,
  close,
}: {
  item: ReviewSubject;
  context: WorkspaceContext;
  close: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    if (!dialog.current?.open) dialog.current?.showModal();
  }, []);
  return (
    <dialog
      ref={dialog}
      className="review-report-dialog"
      aria-labelledby="agent-output-title"
      onClose={close}
    >
      <header className="agent-heading">
        <div>
          <h2 id="agent-output-title">Agent output</h2>
          <WorkspaceContextHeader {...context} />
        </div>
        <button
          type="button"
          className="close-x"
          autoFocus
          onClick={() => dialog.current?.close()}
          aria-label="Close output"
          title="Close output"
        >
          ×
        </button>
      </header>
      <pre className="full-review-report">
        {item.reviewCheckOutput ||
          "Output was not captured for this run. Run Assess PR again to capture new output."}
      </pre>
    </dialog>
  );
}

function ReviewCheckCell({
  item,
  target,
  context,
  reviewDecision,
}: {
  item: ReviewSubject;
  // The work item, or the checkout when it has none, whose PR to check.
  target: { workItemId: string } | { checkoutId: string };
  context: WorkspaceContext;
  reviewDecision?: string | null;
}) {
  const cache = useQueryClient();
  const [error, setError] = useState("");
  const [showOutput, setShowOutput] = useState(false);
  const mutationKey = ["check-pr-health", item.id];
  const submitting = useIsMutating({ mutationKey }) > 0;
  const check = useMutation({
    mutationKey,
    mutationFn: () =>
      unwrap(
        rpc.checkPrReviews({
          headers: headers(),
          // The server applies the configured agent's model and effort.
          input: target,
        }),
      ),
    onSuccess: () => cache.invalidateQueries({ queryKey: ["dashboard"] }),
    onError: (error) =>
      setError(error.message || "Could not start the PR health check"),
  });
  const idSuffix = item.id;
  const running =
    item.reviewCheckStatus === "running" &&
    !!item.reviewCheckStartedAt &&
    Date.now() - Date.parse(item.reviewCheckStartedAt) < 20 * 60_000;
  const recommendRecheck =
    !running &&
    reviewDecision === "CHANGES_REQUESTED" &&
    item.reviewCheckActionable !== true;
  return (
    <div className="stack-tight review-check" id={`review-check-${idSuffix}`}>
      <small className="muted">
        Last checked:{" "}
        {item.reviewCheckedAt ? (
          <>
            <time dateTime={item.reviewCheckedAt}>
              {date(item.reviewCheckedAt)}
            </time>
            <span id={`review-data-age-${idSuffix}`}>
              {" · "}
              <ElapsedTime since={Date.parse(item.reviewCheckedAt)} />
            </span>
          </>
        ) : (
          "Never"
        )}
      </small>
      {item.reviewCheckError && (
        <>
          <p role="alert" className="error">
            {item.reviewCheckError}
          </p>
          <button
            type="button"
            id={`agent-output-${idSuffix}`}
            className="secondary small"
            onClick={() => setShowOutput(true)}
          >
            View agent output
          </button>
          {showOutput && (
            <AgentOutputDialog
              item={item}
              context={context}
              close={() => setShowOutput(false)}
            />
          )}
        </>
      )}
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
      <form
        className="review-check-launch"
        onSubmit={(event) => {
          event.preventDefault();
          if (running || cache.isMutating({ mutationKey }) > 0) return;
          setError("");
          check.mutate();
        }}
      >
        <button
          id={`check-reviews-${idSuffix}`}
          className="secondary small"
          aria-busy={submitting || running}
          disabled={submitting || running}
          title={
            running
              ? "The agent is checking this PR. Results appear here when ready."
              : undefined
          }
        >
          {submitting
            ? "Starting…"
            : running
              ? "Assessing PR…"
              : recommendRecheck
                ? "Reassess PR"
                : "Assess PR"}
        </button>
      </form>
    </div>
  );
}
type DialogConfig = {
  title: string;
  description?: string;
  warning?: string;
  fields?: {
    name: string;
    label: string;
    // "radio" shows options as radio buttons instead of a select.
    type?: string;
    required?: boolean;
    maxLength?: number;
    options?: { value: string; label: string; disabled?: boolean }[];
    value?: string;
    // A caution shown under the field for the value currently chosen.
    warning?: (value: string) => string | null;
  }[];
  submit?: string;
  text?: string;
  onSubmit?: (values: Record<string, string>) => Promise<unknown>;
};
function FieldWarning({ id, text }: { id: string; text: string | null }) {
  // Always rendered so screen readers announce the warning when it appears.
  return (
    <span id={id} className="field-warning" role="status">
      {text}
    </span>
  );
}

function Modal({
  config,
  close,
  done,
}: {
  config: DialogConfig;
  close: () => void;
  done: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [choices, setChoices] = useState<Record<string, string>>({});
  const choiceMissing = !!config.fields?.some(
    (f) => f.type === "radio" && f.options && !(choices[f.name] || f.value),
  );
  useEffect(() => {
    ref.current?.showModal();
    return () => ref.current?.close();
  }, []);
  return (
    <dialog
      ref={ref}
      onCancel={(e) => {
        if (busy) e.preventDefault();
        else close();
      }}
      aria-labelledby="dialog-title"
    >
      <form
        onSubmit={async (e) => {
          e.preventDefault();
          if (!config.onSubmit) return;
          setBusy(true);
          setError("");
          try {
            const result = await config.onSubmit(
              Object.fromEntries(new FormData(e.currentTarget)) as Record<
                string,
                string
              >,
            );
            if (result === false) return;
            done();
            close();
          } catch (e) {
            setError(e instanceof Error ? e.message : "Action failed");
          } finally {
            setBusy(false);
          }
        }}
      >
        <div className="dialog-heading">
          <h2 id="dialog-title">{config.title}</h2>
          <button
            type="button"
            className="close-x"
            onClick={close}
            aria-busy={busy}
            disabled={busy}
            aria-label="Close dialog"
          >
            ×
          </button>
        </div>
        {config.description && <p className="muted">{config.description}</p>}
        {config.warning && (
          <p className="dialog-warning" role="status">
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
              <path d="M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0ZM12 9v4m0 4h.01" />
            </svg>
            {config.warning}
          </p>
        )}
        {config.text && (
          <>
            <pre className="helper">{config.text}</pre>
            <Copy text={config.text} />
          </>
        )}
        {config.fields?.map((f) =>
          f.type === "radio" && f.options ? (
            <fieldset
              key={f.name}
              className="dialog-radios"
              aria-label={f.label}
            >
              {f.options.map((o) => (
                <label key={o.value}>
                  <input
                    type="radio"
                    name={f.name}
                    value={o.value}
                    required
                    defaultChecked={f.value === o.value}
                    disabled={o.disabled}
                    onChange={() =>
                      setChoices((choices) => ({
                        ...choices,
                        [f.name]: o.value,
                      }))
                    }
                  />
                  {o.label}
                </label>
              ))}
            </fieldset>
          ) : (
            <label key={f.name}>
              {f.label}
              {f.options ? (
                <select
                  name={f.name}
                  required
                  defaultValue={f.value || ""}
                  aria-describedby={
                    f.warning ? `dialog-${f.name}-warning` : undefined
                  }
                  onChange={(event) => {
                    const value = event.currentTarget.value;
                    setChoices((choices) => ({ ...choices, [f.name]: value }));
                  }}
                >
                  <option value="" disabled>
                    Select…
                  </option>
                  {f.options.map((o) => (
                    <option key={o.value} value={o.value} disabled={o.disabled}>
                      {o.label}
                    </option>
                  ))}
                </select>
              ) : f.type === "textarea" ? (
                <textarea
                  name={f.name}
                  maxLength={f.maxLength}
                  required={f.required !== false}
                  defaultValue={f.value}
                />
              ) : (
                <input
                  name={f.name}
                  type={f.type || "text"}
                  required={f.required !== false}
                  defaultValue={f.value}
                  autoComplete={f.type === "password" ? "new-password" : "off"}
                />
              )}
              {f.warning && (
                <FieldWarning
                  id={`dialog-${f.name}-warning`}
                  text={f.warning(choices[f.name] ?? f.value ?? "")}
                />
              )}
            </label>
          ),
        )}
        {error && (
          <p role="alert" className="error">
            {error}
          </p>
        )}
        {config.onSubmit && (
          <div className="dialog-footer">
            <button
              type="button"
              className="secondary"
              aria-busy={busy}
              disabled={busy}
              onClick={close}
            >
              Cancel
            </button>
            <button aria-busy={busy} disabled={busy || choiceMissing}>
              {busy ? "Working…" : config.submit || "Confirm"}
            </button>
          </div>
        )}
      </form>
    </dialog>
  );
}
type ReservationWorkItem = {
  id: string;
  branch: string | null;
  status: string;
  inserted_at: string;
  pull_request: {
    number: number;
    url: string;
    title: string | null;
    state: string;
  } | null;
  unavailable_reason: string | null;
  branch_mismatch: boolean;
};

// With `primary`, the chosen ticket becomes the work item's primary ticket
// instead of an additional one.
// The ticket ID a branch is named after, such as PROJ-1234 in PROJ-1234 or user/proj-1234-fix.
function branchTicketId(branch?: string | null) {
  return (
    branch
      ?.match(/(?:^|[^A-Za-z0-9])([A-Za-z][A-Za-z0-9]*-\d+)/)?.[1]
      ?.toUpperCase() ?? ""
  );
}

function ReserveExisting({
  checkout,
  workItem,
  branch,
  currentTicket,
  primary = false,
  close,
  done,
}: {
  checkout?: Dashboard["checkouts"][number];
  workItem?: WorkItem;
  branch?: string | null;
  currentTicket?: string;
  primary?: boolean;
  close: () => void;
  done: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const guess = branchTicketId(branch ?? checkout?.branch);
  const initialSearch = guess && guess !== currentTicket ? guess : "";
  const linear = useLinearTicketSearch({ initial: initialSearch });
  const [issueId, setIssueId] = useState("");
  const [choiceOverride, setChoiceOverride] = useState<
    ReservationWorkItem[] | null
  >(null);
  const [workItemChoice, setWorkItemChoice] = useState("");
  const selectTicket = (id: string) => {
    setIssueId(id);
    setChoiceOverride(null);
    setWorkItemChoice("");
  };
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const searching = linear.searching;
  const workItemCandidates = useQuery({
    queryKey: ["reservation-work-items", checkout?.id, issueId],
    queryFn: () =>
      unwrap(
        rpc.reservationWorkItems({
          headers: headers(),
          input: { checkoutId: checkout!.id, issueId },
        }),
      ),
    enabled: !!checkout && !workItem && !!issueId,
    retry: false,
    refetchOnWindowFocus: false,
  });
  const candidates = workItemCandidates.data?.work_items as
    ReservationWorkItem[] | undefined;
  const existingWorkItems =
    choiceOverride ?? (candidates?.length ? candidates : null);
  const checkingWorkItems =
    !!checkout && !workItem && !!issueId && workItemCandidates.isFetching;
  const workItemsFailed =
    !!checkout && !workItem && !!issueId && workItemCandidates.isError;
  useEffect(() => {
    ref.current?.showModal();
    return () => ref.current?.close();
  }, []);
  return (
    <dialog
      ref={ref}
      aria-labelledby="reserve-title"
      onCancel={(event) => {
        if (busy) event.preventDefault();
        else close();
      }}
    >
      <form
        id="reserve-existing-form"
        onSubmit={async (event) => {
          event.preventDefault();
          if (!issueId || searching || checkingWorkItems || workItemsFailed)
            return;
          setBusy(true);
          setError("");
          try {
            if (workItem && primary) {
              await unwrap(
                rpc.setPrimaryWorkItemTicket({
                  headers: headers(),
                  input: { workItemId: workItem.id, issueId },
                }),
              );
            } else if (workItem) {
              await unwrap(
                rpc.addWorkItemTicket({
                  headers: headers(),
                  input: { workItemId: workItem.id, issueId },
                }),
              );
            } else if (checkout) {
              const result = await unwrap(
                rpc.reserveLinearCheckout({
                  headers: headers(),
                  input: {
                    checkoutId: checkout.id,
                    issueId,
                    workItemId:
                      workItemChoice && workItemChoice !== "new"
                        ? workItemChoice
                        : undefined,
                    createNew: workItemChoice === "new",
                  },
                }),
              );
              if (result.requires_work_item_choice) {
                setChoiceOverride(result.work_items as ReservationWorkItem[]);
                setWorkItemChoice("");
                return;
              }
            }
            done();
            close();
          } catch (error) {
            setError(
              error instanceof Error ? error.message : "Reservation failed",
            );
          } finally {
            setBusy(false);
          }
        }}
      >
        <h2 id="reserve-title">
          {workItem && primary
            ? "Change primary ticket"
            : workItem
              ? "Add ticket to work item"
              : "Reserve checkout for ticket"}
        </h2>
        {checkout && (
          <p>
            <code>{checkout.path}</code>
          </p>
        )}
        <p>
          {workItem && primary
            ? "Choose one of this work item's other tickets, or find any ticket. The current primary ticket stays on the work item as an additional ticket. The branch, PR, and reservation are unchanged."
            : workItem
              ? "Additional tickets share this work item's branch, PR, and workflow. The ticket continues to name the branch."
              : "Choose a ticket to reserve this checkout. If the ticket has unreserved workspaces for this repository, choose one to continue or create a new workspace."}
        </p>
        {workItem && primary && workItem.additionalTickets.length > 0 && (
          <fieldset className="stack-tight" disabled={busy}>
            <legend>This work item's other tickets</legend>
            {workItem.additionalTickets.map((ticket) => (
              <label key={ticket.id} htmlFor={`primary-ticket-${ticket.id}`}>
                <input
                  id={`primary-ticket-${ticket.id}`}
                  type="radio"
                  name="primary-ticket"
                  checked={issueId === ticket.linearId}
                  onChange={() => {
                    linear.clear();
                    selectTicket(ticket.linearId);
                  }}
                />{" "}
                {ticket.identifier} · {ticket.title}
              </label>
            ))}
          </fieldset>
        )}
        <LinearTicketSearch
          state={linear}
          id="reserve-ticket-search"
          disabled={busy}
          onChange={() => selectTicket("")}
        >
          {(page) =>
            page.nodes.length > 0 && (
              <fieldset
                className="reserve-ticket-results"
                id="reserve-ticket-results"
                disabled={busy}
              >
                <legend>
                  {page.source === "cache"
                    ? "Tracked tickets"
                    : "Linear tickets"}
                </legend>
                <div className="reserve-ticket-list">
                  {page.nodes.map((ticket) => (
                    <label key={ticket.id} className="reserve-ticket-option">
                      <input
                        type="radio"
                        name="reserve-ticket"
                        value={ticket.id}
                        required
                        checked={issueId === ticket.id}
                        disabled={
                          !primary &&
                          workItem?.additionalTickets.some(
                            (t) => t.linearId === ticket.id,
                          )
                        }
                        onChange={() => selectTicket(ticket.id)}
                      />
                      <span>
                        <LinearTicketLink node={ticket} /> · {ticket.title}
                      </span>
                    </label>
                  ))}
                </div>
              </fieldset>
            )
          }
        </LinearTicketSearch>
        {checkingWorkItems && (
          <p role="status">Finding available workspaces…</p>
        )}
        {workItemsFailed && (
          <p role="alert">
            {workItemCandidates.error?.message}{" "}
            <button
              type="button"
              onClick={() => void workItemCandidates.refetch()}
            >
              Retry workspace lookup
            </button>
          </p>
        )}
        {existingWorkItems && (
          <fieldset className="reservation-work-item-choices" disabled={busy}>
            <legend>Choose a workspace for this ticket</legend>
            <p>
              These workspaces are unreserved. Choose one to keep its branch,
              pull request, status, and history. Terminal sessions stay with
              their original checkout.
            </p>
            {existingWorkItems.map((item) => (
              <div className="reservation-work-item-option" key={item.id}>
                <label htmlFor={`reuse-work-item-${item.id}`}>
                  <input
                    id={`reuse-work-item-${item.id}`}
                    type="radio"
                    name="work-item-choice"
                    value={item.id}
                    checked={workItemChoice === item.id}
                    disabled={!!item.unavailable_reason}
                    onChange={() => setWorkItemChoice(item.id)}
                  />
                  <span>
                    <strong>{item.branch || "No recorded branch"}</strong> ·{" "}
                    {labels[item.status] || item.status}
                  </span>
                  {workItemChoice === item.id && (
                    <span className="work-item-selected">Selected</span>
                  )}
                </label>
                <div className="reservation-work-item-meta">
                  {item.pull_request ? (
                    <PullRequestLink
                      href={item.pull_request.url}
                      title={item.pull_request.title}
                    >
                      PR #{item.pull_request.number} · {item.pull_request.state}
                    </PullRequestLink>
                  ) : (
                    <span className="muted">No pull request</span>
                  )}
                  <small>Created {date(item.inserted_at)}</small>
                </div>
                {item.unavailable_reason && <p>{item.unavailable_reason}</p>}
                {item.branch_mismatch && (
                  <p className="muted">
                    This checkout is on {checkout?.branch || "a detached HEAD"}.
                    The workspace's branch stays unchanged; no Git files or
                    branches are changed by reserving.
                  </p>
                )}
              </div>
            ))}
            <label
              className="reservation-work-item-option"
              htmlFor="reserve-new-work-item"
            >
              <input
                id="reserve-new-work-item"
                type="radio"
                name="work-item-choice"
                value="new"
                checked={workItemChoice === "new"}
                onChange={() => setWorkItemChoice("new")}
              />
              <span>Create a new workspace for this ticket</span>
              {workItemChoice === "new" && (
                <span className="work-item-selected">Selected</span>
              )}
            </label>
          </fieldset>
        )}
        {error && (
          <p role="alert" className="error">
            {error}
          </p>
        )}
        <div className="dialog-footer">
          <button
            type="button"
            className="secondary"
            aria-busy={busy}
            disabled={busy}
            onClick={close}
          >
            Cancel
          </button>
          <button
            id="confirm-checkout-reservation"
            aria-busy={busy}
            disabled={
              busy ||
              !issueId ||
              searching ||
              checkingWorkItems ||
              workItemsFailed ||
              (existingWorkItems !== null && !workItemChoice)
            }
          >
            {busy
              ? "Saving…"
              : workItem && primary
                ? "Make primary"
                : workItem
                  ? "Add ticket"
                  : workItemChoice === "new"
                    ? "Create workspace and reserve"
                    : existingWorkItems
                      ? "Use workspace and reserve"
                      : "Reserve"}
          </button>
        </div>
      </form>
    </dialog>
  );
}

function UserMenu({
  username,
  admin,
  firstName,
  lastName,
  editProfile,
}: {
  username: string;
  admin?: boolean;
  firstName?: string | null;
  lastName?: string | null;
  editProfile: () => void;
}) {
  const menu = useRef<HTMLDetailsElement>(null);
  const [open, setOpen] = useState(false);
  useTopBarPopup(
    "account",
    open,
    () => {
      if (menu.current) menu.current.open = false;
    },
    "#user-account-menu",
  );
  const name = [firstName, lastName].filter(Boolean).join(" ");
  const initials = [firstName, lastName]
    .map((part) => Array.from(part?.trim() || "")[0] || "")
    .join("")
    .toLocaleUpperCase();
  // Like the agent inbox, the menu closes on Escape, a click outside it, or
  // another top bar popup opening.
  useEffect(() => {
    const escape = (event: KeyboardEvent) => {
      if (event.key === "Escape" && menu.current?.open) {
        menu.current.open = false;
        menu.current.querySelector("summary")?.focus();
      }
    };
    document.addEventListener("keydown", escape);
    return () => document.removeEventListener("keydown", escape);
  }, []);
  return (
    <details
      id="user-account-menu"
      className="user-account-menu"
      ref={menu}
      onToggle={(event) => setOpen(event.currentTarget.open)}
    >
      <summary
        aria-label={`Account menu for ${username}`}
        aria-describedby="user-account-tooltip"
        title="Me"
      >
        <span aria-hidden="true">{initials || "?"}</span>
        <span id="user-account-tooltip" className="sr-only">
          Signed in as {username}. Your Linear credentials are encrypted and
          associated with your user.
        </span>
      </summary>
      <div className="user-account-panel">
        <button
          id="close-user-account-menu"
          type="button"
          className="close-x user-account-close"
          aria-label="Close account menu"
          title="Close account menu"
          onClick={() => {
            if (menu.current) menu.current.open = false;
          }}
        >
          ×
        </button>
        <small>Signed in as</small>
        {name && <strong>{name}</strong>}
        <small>{username}</small>
        <button
          className="quiet"
          id="edit-user-profile"
          onClick={() => {
            if (menu.current) menu.current.open = false;
            editProfile();
          }}
        >
          Edit profile
        </button>
        {admin && (
          <a href="/users" id="manage-users">
            Manage users
          </a>
        )}
        <form method="post" action="/sign-out">
          <input type="hidden" name="_method" value="delete" />
          <input
            type="hidden"
            name="_csrf_token"
            value={
              document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')
                ?.content || ""
            }
          />
          <button type="submit" id="user-logout">
            Log out <span aria-hidden="true">↗</span>
          </button>
        </form>
      </div>
    </details>
  );
}

type TicketSearchFilters = {
  teamPrefixes: string[];
  assigneeIds: string[];
  cycleIds: string[];
  statusIds: string[];
};

function loadTicketSearchFilters(): TicketSearchFilters {
  const filters: TicketSearchFilters = {
    teamPrefixes: [],
    assigneeIds: [],
    cycleIds: [],
    statusIds: [],
  };
  try {
    const stored: unknown = JSON.parse(
      localStorage.getItem("minions.ticket-search-filters") || "null",
    );
    if (stored && typeof stored === "object") {
      for (const key of Object.keys(filters) as (keyof TicketSearchFilters)[]) {
        const values = (stored as Record<string, unknown>)[key];
        if (Array.isArray(values)) {
          filters[key] = values.filter(
            (value): value is string =>
              typeof value === "string" && value.length > 0,
          );
        }
      }
    }
  } catch {
    /* Search still works when storage is unavailable or contains invalid JSON. */
  }
  return filters;
}

function TicketSearchFilter({
  kind,
  label,
  teamPrefixes,
  selected,
  onChange,
}: {
  kind: "team" | "assignee" | "cycle" | "status";
  label: string;
  teamPrefixes: string[];
  selected: string[];
  onChange: (ids: string[]) => void;
}) {
  const [open, setOpen] = useState(false);
  const [search, setSearch] = useState("");
  const options = useQuery<{ options: { id: string; label: string }[] }>({
    queryKey: [
      "linear-search-options",
      kind,
      kind === "assignee" || kind === "team" ? [] : teamPrefixes,
    ],
    queryFn: () =>
      unwrap(
        rpc.linearSearchOptions({
          headers: headers(),
          input: {
            kind,
            teamPrefixes:
              kind === "assignee" || kind === "team" ? [] : teamPrefixes,
          },
        }),
      ) as Promise<{ options: { id: string; label: string }[] }>,
    enabled: open,
    staleTime: 300_000,
    retry: false,
  });
  return (
    <details
      name="ticket-search-filter"
      className="ticket-search-filter"
      onToggle={(event) => setOpen(event.currentTarget.open)}
    >
      <summary id={`ticket-${kind}-filter-toggle`}>
        {label}
        <FilterCountChip
          id={`clear-ticket-${kind}-filter`}
          // One filter, however many values are checked.
          count={selected.length > 0 ? 1 : 0}
          clearLabel={`Clear ${label.toLowerCase()} filter`}
          onClear={() => onChange([])}
        />
      </summary>
      <div className="ticket-search-filter-menu">
        <input
          id={`ticket-${kind}-options-search`}
          type="search"
          aria-label={`Find ${label.toLowerCase()} options`}
          placeholder={`Find ${label.toLowerCase()}…`}
          value={search}
          onChange={(event) => setSearch(event.target.value)}
        />
        {options.isPending && <p role="status">Loading…</p>}
        {options.isError && (
          <p role="alert">
            {options.error.message}{" "}
            <button
              type="button"
              className="quiet small"
              onClick={() => void options.refetch()}
            >
              Retry
            </button>
          </p>
        )}
        <div
          className="ticket-search-filter-options"
          role="group"
          aria-label={label}
        >
          {options.data?.options
            .filter((option) =>
              option.label.toLowerCase().includes(search.toLowerCase()),
            )
            .map((option) => (
              <label key={option.id}>
                <input
                  type="checkbox"
                  checked={selected.includes(option.id)}
                  onChange={(event) =>
                    onChange(
                      event.target.checked
                        ? [...selected, option.id]
                        : selected.filter((id) => id !== option.id),
                    )
                  }
                />
                <span>{option.label}</span>
              </label>
            ))}
          {options.data &&
            !options.data.options.some((option) =>
              option.label.toLowerCase().includes(search.toLowerCase()),
            ) && <p>No matching options.</p>}
        </div>
        <button
          type="button"
          className="quiet small"
          disabled={!selected.length}
          onClick={() => onChange([])}
        >
          Clear {label.toLowerCase()}
        </button>
      </div>
    </details>
  );
}

type TicketSearchResult = {
  term: string;
  nodes: {
    id: string;
    identifier: string;
    title: string;
    url: string;
    trackedTicketId?: string | null;
    assignee?: { name?: string | null; displayName?: string | null } | null;
    cycle?: { name?: string | null; number?: number | null } | null;
    state?: { name?: string | null } | null;
    parent?: {
      identifier: string;
      title?: string | null;
      url?: string | null;
    } | null;
  }[];
  pageInfo: { hasNextPage: boolean; endCursor: string | null };
  source: string;
};

function useWorkspaceFilter(
  field:
    | "checkout"
    | "repository"
    | "ticket"
    | "description"
    | "pr"
    | "branch"
    | "reservation"
    | "checks"
    | "approval"
    | "analysis"
    | "git"
    | "prStatus"
    | "conflicts"
    | "status",
  hash: string,
  visit: number,
) {
  const key = `minions.workspace-filter.${field}`;
  const load = () => {
    if (hash) {
      return field === "ticket" && hash.startsWith("#workspace?")
        ? new URLSearchParams(hash.split("?")[1]).get("ticket") || ""
        : "";
    }
    try {
      return localStorage.getItem(key) || "";
    } catch {
      return "";
    }
  };
  const [state, setState] = useState(() => ({ visit, value: load() }));
  // A hash scopes filters to this navigation; saved preferences stay untouched.
  // Each navigation starts fresh, even one that repeats the current hash.
  const value = state.visit === visit ? state.value : load();
  const setValue = (value: string) => {
    setState({ visit, value });
    if (hash) return;
    try {
      if (value) localStorage.setItem(key, value);
      else localStorage.removeItem(key);
    } catch {
      /* Filtering still works when browser storage is unavailable. */
    }
  };
  return [value, setValue] as const;
}

// Tracked-ticket and checkout filters persist across reloads in this browser.
function useTicketFilter(
  field:
    | "search"
    | "identifier"
    | "linearStatus"
    | "cycle"
    | "archived"
    | "hasCheckout",
) {
  return useStoredFilter(`minions.ticket-filter.${field}`);
}

function useCheckoutsFilter(
  field:
    | "name"
    | "ticket"
    | "description"
    | "pr"
    | "branch"
    | "repository"
    | "reservation"
    | "git"
    | "status",
) {
  return useStoredFilter(`minions.checkouts-filter.${field}`);
}

type FilterPair = readonly [string, (value: string) => void];

// Saved filters that a link can lift for one visit, to show the row it points
// at: while lifted they read empty and stay saved. Editing one then saves
// what the page showed plus the edit. The next navigation restores them.
function useLiftableFilters<K extends string>(
  stored: Record<K, FilterPair>,
  visit: number,
) {
  const [liftedVisit, setLiftedVisit] = useState<number | null>(null);
  const lifted = liftedVisit === visit;
  // Edits made in one go (such as Clear filters) build on each other.
  const edits = useRef<Record<string, string> | null>(null);
  edits.current = null;
  const filters = Object.fromEntries(
    Object.entries<FilterPair>(stored).map(([field, [value, save]]) => [
      field,
      [
        lifted ? "" : value,
        (next: string) => {
          if (!lifted) return save(next);
          const all = (edits.current ??= Object.fromEntries(
            Object.keys(stored).map((name) => [name, ""]),
          ));
          all[field] = next;
          for (const [name, [, saveField]] of Object.entries<FilterPair>(
            stored,
          ))
            saveField(all[name]);
          setLiftedVisit(null);
        },
      ] as FilterPair,
    ]),
  ) as Record<K, FilterPair>;
  return { filters, lift: () => setLiftedVisit(visit) };
}

function useStoredFilter(key: string) {
  const [value, setState] = useState(() => {
    try {
      return localStorage.getItem(key) || "";
    } catch {
      return "";
    }
  });
  const setValue = (value: string) => {
    setState(value);
    try {
      if (value) localStorage.setItem(key, value);
      else localStorage.removeItem(key);
    } catch {
      /* Filtering still works when browser storage is unavailable. */
    }
  };
  return [value, setValue] as const;
}

const gitStatusFilterOptions = [
  {
    value: "clean",
    label: "Clean",
    title: "Show checkouts with no uncommitted changes or local commits",
  },
  {
    value: "uncommitted",
    label: "Uncommitted changes",
    title: "Show checkouts with uncommitted changes",
  },
  {
    value: "local",
    label: "Local commits",
    title: "Show checkouts with commits not on any remote branch",
  },
  {
    value: "gone",
    label: "Remote branch deleted",
    title: "Show checkouts whose remote branch was deleted",
  },
];

// Multi-select over work item statuses, saved as a comma-separated list; none selected shows all.
function WorkspaceStatusFilter({
  value,
  onChange,
}: {
  value: string[];
  onChange: (value: string[]) => void;
}) {
  const summary =
    value.length === 0
      ? "Any"
      : value.length === 1
        ? labels[value[0]]
        : `${value.length} selected`;
  return (
    <div className="workspace-filter-field">
      <span className="workspace-filter-label" id="workspace-status-label">
        Workflow status
      </span>
      <div className="workspace-filter-control">
        <details
          id="workspace-status-filter"
          className="ticket-search-filter workspace-status-filter"
        >
          <summary
            id="workspace-status-filter-toggle"
            aria-labelledby="workspace-status-label workspace-status-filter-toggle"
          >
            <span className={value.length ? undefined : "muted"}>
              {summary}
            </span>
          </summary>
          <div className="ticket-search-filter-menu">
            <div
              className="ticket-search-filter-options"
              role="group"
              aria-labelledby="workspace-status-label"
            >
              {Object.entries(labels).map(([status, label]) => (
                <label key={status}>
                  <input
                    id={`workspace-status-${status}`}
                    type="checkbox"
                    checked={value.includes(status)}
                    onChange={(event) =>
                      onChange(
                        event.target.checked
                          ? Object.keys(labels).filter(
                              (key) => key === status || value.includes(key),
                            )
                          : value.filter((key) => key !== status),
                      )
                    }
                  />
                  <span>{label}</span>
                </label>
              ))}
            </div>
            <button
              id="clear-workspace-status-filter"
              type="button"
              className="quiet small"
              disabled={!value.length}
              onClick={() => onChange([])}
            >
              Clear workflow status
            </button>
          </div>
        </details>
      </div>
    </div>
  );
}

function CardCheckoutControls({ children }: { children: React.ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const controls = ref.current!;
    const panel = controls.closest<HTMLElement>(".checkout-panel")!;
    const resize = () =>
      panel.style.setProperty(
        "--checkout-controls-height",
        `${controls.getBoundingClientRect().height}px`,
      );
    const observer = new ResizeObserver(resize);
    observer.observe(controls);
    resize();
    return () => {
      observer.disconnect();
      panel.style.removeProperty("--checkout-controls-height");
    };
  }, []);
  return (
    <div ref={ref} className="workspace-card-controls">
      {children}
    </div>
  );
}

// The panel's filters come back through JumpToFilters, as on other panels.
// While a panel scrolls up under a sticky tab bar, the bar draws the panel's
// rounded top just below itself, at the panel's own width, so the panel
// doesn't end in a flat cut.
function usePanelCap(
  ref: React.RefObject<HTMLElement | null>,
  active: boolean,
  shown: string,
) {
  useEffect(() => {
    const bar = ref.current;
    if (!active || !bar) return;
    const update = () => {
      const barBox = bar.getBoundingClientRect();
      // The margin kept between the bar and the panel, if any.
      const gap =
        parseFloat(getComputedStyle(bar).getPropertyValue("--panel-gap")) || 0;
      const edge = barBox.bottom + gap;
      // The outermost panel crossing the bar's bottom edge, if any.
      const covered = [
        ...(bar.parentElement?.querySelectorAll<HTMLElement>(".panel") ?? []),
      ].find((panel) => {
        if (!panel.offsetParent) return false;
        const box = panel.getBoundingClientRect();
        return box.top < edge && box.bottom > edge + 20;
      });
      if (!covered) {
        delete bar.dataset.capped;
        return;
      }
      const box = covered.getBoundingClientRect();
      bar.style.setProperty("--panel-cap-left", `${box.left - barBox.left}px`);
      bar.style.setProperty("--panel-cap-width", `${box.width}px`);
      bar.dataset.capped = "";
    };
    window.addEventListener("scroll", update, { passive: true });
    window.addEventListener("resize", update);
    update();
    return () => {
      window.removeEventListener("scroll", update);
      window.removeEventListener("resize", update);
    };
  }, [ref, active, shown]);
}

function CheckoutNavigation({ children }: { children: React.ReactNode }) {
  const ref = useRef<HTMLElement>(null);
  useLayoutEffect(() => {
    const navigation = ref.current!;
    const panel = navigation.closest<HTMLElement>(".checkout-panel")!;
    // The Checkouts view's tab bar also sticks under the app header, so the
    // jump bar sticks below it.
    const tabBar = navigation
      .closest(".content")
      ?.querySelector<HTMLElement>(".sticky-tab-bar");
    const resize = () => {
      panel.style.setProperty(
        "--checkout-navigation-height",
        `${navigation.getBoundingClientRect().height}px`,
      );
      panel.style.setProperty(
        "--checkout-tab-bar-height",
        `${tabBar?.getBoundingClientRect().height || 0}px`,
      );
    };
    const observer = new ResizeObserver(resize);
    observer.observe(navigation);
    if (tabBar) observer.observe(tabBar);
    resize();
    return () => {
      observer.disconnect();
      panel.style.removeProperty("--checkout-navigation-height");
      panel.style.removeProperty("--checkout-tab-bar-height");
    };
  }, []);

  return (
    <nav
      ref={ref}
      id="workspace-checkout-navigation"
      className="workspace-checkout-navigation"
      aria-label="Jump to checkout"
    >
      <div className="workspace-checkout-links">{children}</div>
    </nav>
  );
}

// The Checkouts jump bar for tables whose rows carry a checkout anchor.
function CheckoutJumpBar({
  checkouts,
}: {
  checkouts: { anchor: string; label: string }[];
}) {
  if (!checkouts.length) return null;
  return (
    <CheckoutNavigation>
      {checkouts.map(({ anchor, label }) => (
        <a
          key={anchor}
          href={`#${anchor}`}
          onClick={(event) => {
            if (
              event.button !== 0 ||
              event.metaKey ||
              event.ctrlKey ||
              event.shiftKey ||
              event.altKey
            )
              return;
            // Rows are reached without touching the URL.
            event.preventDefault();
            scrollToWorkspaceCheckout(event.currentTarget.hash);
          }}
        >
          {label}
        </a>
      ))}
    </CheckoutNavigation>
  );
}

const settingsTabs = [
  { id: "guide", label: "User guide" },
  { id: "roots", label: "Directories" },
  { id: "linear", label: "Linear" },
  { id: "git", label: "GitHub" },
  { id: "terminal", label: "Terminal" },
  { id: "tmux", label: "tmux" },
  { id: "session", label: "Sign-in" },
  { id: "harnesses", label: "Harnesses" },
  { id: "skills", label: "Skills" },
  { id: "models", label: "Models" },
  { id: "prompt", label: "Prompts" },
  { id: "refresh", label: "Refresh" },
] as const;
type SettingsTab = (typeof settingsTabs)[number]["id"];
const SETTINGS_TAB_IDS = settingsTabs.map((tab) => tab.id);

// What the top bar's title and the sidebar call each view.
const VIEW_TITLES = {
  documents: "Documents",
  plans: "Plans",
  checkouts: "Checkouts",
  pullRequests: "Pull Requests",
  tickets: "Tickets",
  work: "Workspace",
  tmux: "Sessions",
  settings: "Settings",
  guide: "User guide",
} as const;

function App() {
  const cache = useQueryClient();
  // The wordmark bounces once when the app starts.
  const [brandIntro, setBrandIntro] = useState(true);
  const skills = useSkillDefinitions();
  const topbarRef = useRef<HTMLElement>(null);
  useLayoutEffect(() => {
    const topbar = topbarRef.current!;
    const shell = topbar.closest<HTMLElement>(".app-shell")!;
    // Overlays render outside the shell, so the root carries the height too.
    const resize = () => {
      for (const element of [shell, document.documentElement])
        element.style.setProperty(
          "--topbar-height",
          `${topbar.offsetHeight}px`,
        );
    };
    const observer = new ResizeObserver(resize);
    observer.observe(topbar);
    resize();
    return () => observer.disconnect();
  }, []);
  // The page, its tab and any linked row come from the URL path.
  const here = useLocationPath();
  // While the path names an open session, the page beneath it stays.
  const route = parseRoute(
    parseSessionPath(here.path)
      ? (sessionReturnPath() ?? "/sessions")
      : here.path,
    SETTINGS_TAB_IDS,
  );
  const view = route.view;
  // Each view's last tab, so returning to a view keeps the tab it was on.
  const lastTabs = useRef({
    tickets: "tracked" as TicketsTab,
    checkouts: "checkouts" as CheckoutsTab,
    settings: DEFAULT_SETTINGS_TAB,
  });
  if (route.view === "tickets" || route.view === "checkouts")
    lastTabs.current[route.view] = route.tab as never;
  if (route.view === "settings") lastTabs.current.settings = route.tab;
  // The last plan shown, so returning to Plans shows it again.
  const lastPlan = useRef<string | undefined>(undefined);
  if (route.view === "plans" && route.planId) lastPlan.current = route.planId;
  const go = (next: Route) => navigate(routePath(next));
  // A view's path, on the tab it was last on.
  const viewPath = (next: View) =>
    routePath(
      next === "tickets" || next === "checkouts" || next === "settings"
        ? ({ view: next, tab: lastTabs.current[next] } as Route)
        : next === "plans"
          ? { view: "plans", planId: lastPlan.current }
          : ({ view: next } as Route),
    );
  const setView = (next: View) => navigate(viewPath(next));
  // The Checkouts row a /checkouts/<id> path asks for, until it is shown.
  const [checkoutsTarget, setCheckoutsTarget] = useState<string | null>(null);
  useEffect(() => {
    if (route.view === "checkouts" && route.checkoutId)
      setCheckoutsTarget(route.checkoutId);
  }, [here]);
  const sessionOpen = useSessionPanelOpen();
  const pageTitle = sessionOpen ? "Session" : VIEW_TITLES[view];
  // The browser tab names the page, so history and bookmarks can tell them apart.
  useEffect(() => {
    document.title = `${pageTitle} · ${appName}`;
  }, [pageTitle]);
  // Each view keeps its own scroll position; one not yet visited opens at the top.
  const viewScroll = useRef<Partial<Record<string, number>>>({});
  const scrolledView = useRef(view);
  useEffect(() => {
    const remember = () => {
      viewScroll.current[scrolledView.current] = window.scrollY;
    };
    window.addEventListener("scroll", remember, { passive: true });
    return () => window.removeEventListener("scroll", remember);
  }, []);
  useLayoutEffect(() => {
    if (scrolledView.current === view) return;
    scrolledView.current = view;
    window.scrollTo({
      top: viewScroll.current[view] ?? 0,
      behavior: "instant",
    });
  }, [view]);
  // A /workspace/tickets/<id> or /workspace/checkouts/<id> path scopes the
  // Workspace filters to that ticket or row, as the row anchor the scroll
  // helpers read. Each navigation re-applies it, even to the same path.
  const workspaceHash =
    route.view !== "work"
      ? ""
      : route.ticket
        ? `#workspace?ticket=${encodeURIComponent(route.ticket)}`
        : route.checkoutId
          ? `#workspace-checkout-${route.checkoutId}`
          : "";
  const workspaceVisit = here.visit;
  const settingsTab = lastTabs.current.settings as SettingsTab;
  const setSettingsTab = (tab: SettingsTab) => go({ view: "settings", tab });
  const checkoutsTab = lastTabs.current.checkouts;
  const setCheckoutsTab = (tab: string) =>
    go({ view: "checkouts", tab: tab as CheckoutsTab });
  const checkoutsBar = useRef<HTMLDivElement>(null);
  usePanelCap(checkoutsBar, view === "checkouts", checkoutsTab);
  const settingsBar = useRef<HTMLDivElement>(null);
  usePanelCap(settingsBar, view === "settings", settingsTab);
  // Pull Requests and Workspace have no tab bar: their panels scroll up under
  // the app header, so the header draws the cap.
  usePanelCap(topbarRef, view === "work" || view === "pullRequests", view);
  const checkoutTabs = [
    { id: "checkouts", label: "Checkouts" },
    { id: "removed", label: "Removed Checkouts" },
  ];
  const [reserveCheckout, setReserveCheckout] = useState<
    Dashboard["checkouts"][number] | null
  >(null);
  const [workspaceTicket, setWorkspaceTicket] = useState<Ticket | null>(null);
  const [creatingCheckout, setCreatingCheckout] = useState(false);
  const [addingCheckout, setAddingCheckout] = useState(false);
  const [cloneTarget, setCloneTarget] = useState<
    Dashboard["checkouts"][number] | null
  >(null);
  const [showScanRootPicker, setShowScanRootPicker] = useState(false);
  const [addTicketsItem, setAddTicketsItem] = useState<WorkItem | null>(null);
  const [primaryTicketItem, setPrimaryTicketItem] = useState<{
    item: WorkItem;
    branch?: string | null;
  } | null>(null);
  const [checkoutSorts, setCheckoutSorts] = useState<CheckoutSort[]>([
    { key: "priority", descending: false },
    { key: "checkout", descending: false },
  ]);
  const [workspaceLayout, setWorkspaceLayout] = useState<"table" | "cards">(
    () => {
      try {
        return localStorage.getItem("minions.workspace-layout") === "cards"
          ? "cards"
          : "table";
      } catch {
        return "table";
      }
    },
  );
  useEffect(() => {
    try {
      localStorage.setItem("minions.workspace-layout", workspaceLayout);
    } catch {
      /* Storage may be unavailable. */
    }
  }, [workspaceLayout]);
  // A link to a Checkouts or Pull Requests row lifts filters that hide it
  // for that visit, without changing the saved filters.
  const checkoutsFilters = useLiftableFilters(
    {
      name: useCheckoutsFilter("name"),
      ticket: useCheckoutsFilter("ticket"),
      description: useCheckoutsFilter("description"),
      pr: useCheckoutsFilter("pr"),
      branch: useCheckoutsFilter("branch"),
      repository: useCheckoutsFilter("repository"),
      git: useCheckoutsFilter("git"),
      status: useCheckoutsFilter("status"),
      // "" shows either, otherwise "reserved" or "unreserved".
      reservation: useCheckoutsFilter("reservation"),
    },
    here.visit,
  );
  const [checkoutsNameFilter, setCheckoutsNameFilter] =
    checkoutsFilters.filters.name;
  const [checkoutsTicketFilter, setCheckoutsTicketFilter] =
    checkoutsFilters.filters.ticket;
  const [checkoutsDescriptionFilter, setCheckoutsDescriptionFilter] =
    checkoutsFilters.filters.description;
  const [checkoutsPrFilter, setCheckoutsPrFilter] = checkoutsFilters.filters.pr;
  const [checkoutsBranchFilter, setCheckoutsBranchFilter] =
    checkoutsFilters.filters.branch;
  const [checkoutsRepositoryFilter, setCheckoutsRepositoryFilter] =
    checkoutsFilters.filters.repository;
  const [checkoutsGitFilter, setCheckoutsGitFilter] =
    checkoutsFilters.filters.git;
  const [checkoutsStatusFilter, setCheckoutsStatusFilter] =
    checkoutsFilters.filters.status;
  const [checkoutsReservationFilter, setCheckoutsReservationFilter] =
    checkoutsFilters.filters.reservation;
  const pullRequestsFilters = useLiftableFilters(
    {
      branch: useStoredFilter("minions.pull-requests-filter.branch"),
      repository: useStoredFilter("minions.pull-requests-filter.repository"),
      number: useStoredFilter("minions.pull-requests-filter.number"),
      ticket: useStoredFilter("minions.pull-requests-filter.ticket"),
      text: useStoredFilter("minions.pull-requests-filter.text"),
      checkout: useStoredFilter("minions.pull-requests-filter.checkout"),
      git: useStoredFilter("minions.pull-requests-filter.git"),
      status: useStoredFilter("minions.pull-requests-filter.status"),
    },
    here.visit,
  );
  const [pullRequestsBranchFilter, setPullRequestsBranchFilter] =
    pullRequestsFilters.filters.branch;
  const [pullRequestsRepositoryFilter, setPullRequestsRepositoryFilter] =
    pullRequestsFilters.filters.repository;
  const [pullRequestsNumberFilter, setPullRequestsNumberFilter] =
    pullRequestsFilters.filters.number;
  const [pullRequestsTicketFilter, setPullRequestsTicketFilter] =
    pullRequestsFilters.filters.ticket;
  const [pullRequestsTextFilter, setPullRequestsTextFilter] =
    pullRequestsFilters.filters.text;
  const [pullRequestsCheckoutFilter, setPullRequestsCheckoutFilter] =
    pullRequestsFilters.filters.checkout;
  const [pullRequestsGitFilter, setPullRequestsGitFilter] =
    pullRequestsFilters.filters.git;
  const [pullRequestsStatusFilter, setPullRequestsStatusFilter] =
    pullRequestsFilters.filters.status;
  const [pullRequestSorts, setPullRequestSorts] = useState<
    ColumnSort<PullRequestSortKey>[]
  >([{ key: "number", descending: true }]);
  const [checkoutNameFilter, setCheckoutNameFilter] = useWorkspaceFilter(
    "checkout",
    workspaceHash,
    workspaceVisit,
  );
  const [workspaceRepositoryFilter, setWorkspaceRepositoryFilter] =
    useWorkspaceFilter("repository", workspaceHash, workspaceVisit);
  const [workspaceTicketFilter, setWorkspaceTicketFilter] = useWorkspaceFilter(
    "ticket",
    workspaceHash,
    workspaceVisit,
  );
  const [workspaceDescriptionFilter, setWorkspaceDescriptionFilter] =
    useWorkspaceFilter("description", workspaceHash, workspaceVisit);
  const [workspacePrFilter, setWorkspacePrFilter] = useWorkspaceFilter(
    "pr",
    workspaceHash,
    workspaceVisit,
  );
  const [workspaceBranchFilter, setWorkspaceBranchFilter] = useWorkspaceFilter(
    "branch",
    workspaceHash,
    workspaceVisit,
  );
  // "" shows either, otherwise "reserved" or "unreserved".
  const [workspaceReservationFilter, setWorkspaceReservationFilter] =
    useWorkspaceFilter("reservation", workspaceHash, workspaceVisit);
  // "" shows either, otherwise "yes" or "no"; pending or unknown checks match neither.
  const [workspaceChecksFilter, setWorkspaceChecksFilter] = useWorkspaceFilter(
    "checks",
    workspaceHash,
    workspaceVisit,
  );
  // "" shows any, otherwise a checkoutApprovalState; checkouts without a synced PR match none.
  const [workspaceApprovalFilter, setWorkspaceApprovalFilter] =
    useWorkspaceFilter("approval", workspaceHash, workspaceVisit);
  // "" shows any, otherwise a reviewAnalysisTone: "attention" or "clear".
  const [workspaceAnalysisFilter, setWorkspaceAnalysisFilter] =
    useWorkspaceFilter("analysis", workspaceHash, workspaceVisit);
  // "" shows any, otherwise "clean", "uncommitted", "local", or "gone".
  const [workspaceGitFilter, setWorkspaceGitFilter] = useWorkspaceFilter(
    "git",
    workspaceHash,
    workspaceVisit,
  );
  // "" shows any, otherwise a PR status column label such as "Open" or "No PR".
  const [workspacePrStatusFilter, setWorkspacePrStatusFilter] =
    useWorkspaceFilter("prStatus", workspaceHash, workspaceVisit);
  // "" shows either, otherwise "yes" or "no"; merged PRs and unknown snapshots match neither.
  const [workspaceConflictsFilter, setWorkspaceConflictsFilter] =
    useWorkspaceFilter("conflicts", workspaceHash, workspaceVisit);
  // Comma-separated work item statuses; empty shows any.
  const [workspaceStatusFilter, setWorkspaceStatusFilter] = useWorkspaceFilter(
    "status",
    workspaceHash,
    workspaceVisit,
  );
  // The row whose work item history is open, and those work items.
  const [history, setHistory] = useState<{
    view: string;
    subject: string;
    itemIds: string[];
  } | null>(null);
  const historyItemIds =
    history?.view === view ? [...history.itemIds].sort() : [];
  // The ticket whose description modal is open.
  const [descriptionTicketId, setDescriptionTicketId] = useState<string | null>(
    null,
  );
  // A checkout link elsewhere on the page (sessions menu, hover cards, the
  // agent inbox) shows its Checkouts row, leaving any open session.
  useEffect(() => {
    const show = (event: Event) => {
      closeSessionPanels();
      navigate(checkoutRowPath((event as CustomEvent<string>).detail));
    };
    window.addEventListener(SHOW_CHECKOUT_ROW, show);
    return () => window.removeEventListener(SHOW_CHECKOUT_ROW, show);
  }, []);
  // Tracked-ticket filters are saved in this browser. A /tickets/<identifier>
  // link filters to that ticket for this visit only, leaving them untouched;
  // changing a filter there keeps what the link showed, saves it, and leaves
  // the link's path.
  const storedTicketFilters = {
    search: useTicketFilter("search"),
    identifier: useTicketFilter("identifier"),
    cycle: useTicketFilter("cycle"),
    linearStatus: useTicketFilter("linearStatus"),
    archived: useTicketFilter("archived"),
    hasCheckout: useTicketFilter("hasCheckout"),
  };
  const linkedTicket = route.view === "tickets" ? route.ticket : undefined;
  // Edits made in one go there (such as Clear filters) build on each other.
  const linkedEdits = useRef<Record<string, string> | null>(null);
  linkedEdits.current = null;
  const ticketFilter = (field: keyof typeof storedTicketFilters) => {
    const linkedValue = (name: string) =>
      name === "identifier" ? linkedTicket! : "";
    const value = linkedTicket
      ? linkedValue(field)
      : storedTicketFilters[field][0];
    const setValue = (next: string) => {
      if (!linkedTicket) return storedTicketFilters[field][1](next);
      const edits = (linkedEdits.current ??= Object.fromEntries(
        Object.keys(storedTicketFilters).map((name) => [
          name,
          linkedValue(name),
        ]),
      ));
      edits[field] = next;
      for (const [name, [, save]] of Object.entries(storedTicketFilters))
        save(edits[name]);
      navigate(routePath({ view: "tickets", tab: "tracked" }), {
        replace: true,
      });
    };
    return [value, setValue] as const;
  };
  const [manualTicketSearch, setSearch] = ticketFilter("search");
  const [linearTerm, setLinearTerm] = useState("");
  const ticketsTab = lastTabs.current.tickets;
  const setTicketsTab = (tab: string) =>
    go({ view: "tickets", tab: tab as TicketsTab });
  const ticketsBar = useRef<HTMLDivElement>(null);
  usePanelCap(ticketsBar, view === "tickets", ticketsTab);
  const search = manualTicketSearch;
  const [ticketIdentifier, setTicketIdentifier] = ticketFilter("identifier");
  const [ticketCycle, setTicketCycle] = ticketFilter("cycle");
  const [ticketLinearStatus, setTicketLinearStatus] =
    ticketFilter("linearStatus");
  const [ticketArchived, setTicketArchived] = ticketFilter("archived");
  const [ticketHasCheckout, setTicketHasCheckout] = ticketFilter("hasCheckout");
  const [ticketSorts, setTicketSorts] = useState<ColumnSort<TicketSortKey>[]>(
    [],
  );
  const ticketOptions = {
    identifier: ticketIdentifier,
    linearStatus: ticketLinearStatus,
    cycle: ticketCycle,
    archived: ticketArchived === "" ? undefined : ticketArchived === "true",
    hasCheckout:
      ticketHasCheckout === "" ? undefined : ticketHasCheckout === "true",
    sort: ticketSorts.map(({ key, descending }) =>
      descending ? `-${key}` : key,
    ),
  };
  const [offset, setOffset] = useState(0);
  const sessionSnapshot = useSessionSnapshot(
    true,
    view === "work" || view === "checkouts",
  );
  const activeSessions = hasActiveSessions(sessionSnapshot.data);
  const refreshSettings = useRefreshSettings();
  const gitRefreshInterval = refreshSettings.data
    ? (activeSessions
        ? refreshSettings.data.git_active_seconds
        : refreshSettings.data.git_idle_seconds) * 1000
    : false;
  const gitState = useQuery({
    queryKey: ["git-state"],
    queryFn: () => unwrap(rpc.refreshGitState({ headers: headers() })),
    enabled:
      !!refreshSettings.data && (view === "work" || view === "checkouts"),
    staleTime: gitRefreshInterval || 0,
    refetchOnWindowFocus: "always",
    refetchIntervalInBackground: false,
    refetchInterval: gitRefreshInterval,
  });
  useEffect(() => {
    if (gitState.dataUpdatedAt && gitState.data?.refreshed) {
      void cache.invalidateQueries({ queryKey: ["dashboard", "view"] });
    }
  }, [cache, gitState.dataUpdatedAt]);
  const query = useQuery({
    queryKey: [
      "dashboard",
      "view",
      view,
      offset,
      search,
      ticketOptions,
      ticketsTab,
      historyItemIds,
    ],
    queryFn: () =>
      loadDashboard(cache, {
        offset,
        search,
        ticketOptions,
        ticketsVisible: view === "tickets" && ticketsTab === "tracked",
        historyItemIds,
      }),
    placeholderData: keepPreviousData,
    refetchOnWindowFocus: "always",
    refetchIntervalInBackground: false,
    refetchInterval: (query) => {
      if (
        view === "settings" ||
        view === "tmux" ||
        view === "documents" ||
        view === "plans"
      )
        return false;
      const data = query.state.data;
      const activeWork =
        data?.items.some((item) => item.preparation === "running") ||
        data?.prReports.some(
          (report) =>
            report.reviewCheckStatus === "running" &&
            !!report.reviewCheckStartedAt &&
            Date.now() - Date.parse(report.reviewCheckStartedAt) < 20 * 60_000,
        );
      return activeWork ? 5_000 : 60_000;
    },
  });
  const [receivedAt, setReceivedAt] = useState<number | null>(null);
  const [manualRefreshing, setManualRefreshing] = useState(false);
  useEffect(() => {
    if (query.dataUpdatedAt > 0 && !query.isPlaceholderData) {
      setReceivedAt(query.dataUpdatedAt);
    }
  }, [query.dataUpdatedAt, query.isPlaceholderData]);
  const [ticketSearchActive, setTicketSearchActive] = useState(false);
  const [ticketSearchFilters, setTicketSearchFilters] =
    useState<TicketSearchFilters>(loadTicketSearchFilters);
  useEffect(() => {
    try {
      if (
        Object.values(ticketSearchFilters).some((values) => values.length > 0)
      ) {
        localStorage.setItem(
          "minions.ticket-search-filters",
          JSON.stringify(ticketSearchFilters),
        );
      } else {
        localStorage.removeItem("minions.ticket-search-filters");
      }
    } catch {
      /* Search still works when browser storage is unavailable. */
    }
  }, [ticketSearchFilters]);
  const hasTicketSearchFilters = Object.values(ticketSearchFilters).some(
    (ids) => ids.length > 0,
  );
  const [linearRequest, setLinearRequest] = useState<{
    term: string;
    afterCursor?: string;
  }>({ term: "" });
  const [trackedCursor, setTrackedCursor] = useState<string | undefined>();
  const linearSearchTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => {
    if (view !== "tickets" || ticketsTab !== "search") {
      setTicketSearchActive(false);
      return;
    }
    if (!ticketSearchActive) return;
    linearSearchTimer.current = setTimeout(() => {
      setTrackedCursor(undefined);
      setLinearRequest({ term: linearTerm.trim() });
    }, 400);
    return () => {
      if (linearSearchTimer.current) clearTimeout(linearSearchTimer.current);
    };
  }, [linearTerm, view, ticketSearchActive, ticketsTab]);
  const searchEnabled =
    ticketSearchActive &&
    ticketsTab === "search" &&
    view === "tickets" &&
    (!!linearRequest.term || hasTicketSearchFilters) &&
    linearRequest.term === linearTerm.trim();
  const searchOptions = (
    source: "tracked" | "linear",
    afterCursor?: string,
  ) => ({
    queryKey: [
      "ticket-search",
      source,
      linearRequest.term,
      ticketSearchFilters,
      afterCursor,
    ],
    queryFn: async (): Promise<TicketSearchResult> => {
      const result = await unwrap(
        rpc.searchLinear({
          headers: headers(),
          input: {
            term: linearRequest.term,
            afterCursor,
            source,
            ...ticketSearchFilters,
          },
        }),
      );
      return {
        term: linearRequest.term,
        nodes: result.nodes,
        pageInfo: result.pageInfo,
        source: result.source,
      };
    },
    enabled: searchEnabled,
    retry: false,
    refetchOnWindowFocus: false,
  });
  const trackedSearch = useQuery(searchOptions("tracked", trackedCursor));
  const linearSearch = useQuery(
    searchOptions("linear", linearRequest.afterCursor),
  );
  const searchLinear = (term: string, afterCursor?: string) => {
    setTicketSearchActive(true);
    if (linearSearchTimer.current) clearTimeout(linearSearchTimer.current);
    setTrackedCursor(undefined);
    if (
      ticketSearchActive &&
      term === linearRequest.term &&
      afterCursor === linearRequest.afterCursor
    ) {
      void linearSearch.refetch();
      void trackedSearch.refetch();
    } else {
      setLinearRequest({ term, afterCursor });
    }
  };
  const [dialog, setDialog] = useState<DialogConfig | null>(null);
  const [notice, setNotice] = useState(() => {
    const result = document.getElementById("app")?.dataset.linear || null;
    switch (result) {
      case null:
        return "";
      case "connected":
        return "Linear connected for your account. Search for a ticket to get started.";
      case "configure_first":
        return "Linear OAuth isn't set up yet. An administrator must enter the OAuth app's client ID and secret in Settings → Linear → OAuth app settings.";
      case "denied":
        return "Linear authorization was cancelled. Nothing changed.";
      default:
        return "Linear authorization did not complete. Check the OAuth app settings and reconnect; the server log names the cause.";
    }
  });
  // Notices other parts of the page ask for, e.g. that a linked session ended.
  useEffect(() => {
    const show = (event: Event) =>
      setNotice((event as CustomEvent<string>).detail);
    window.addEventListener(SHOW_NOTICE, show);
    return () => window.removeEventListener(SHOW_NOTICE, show);
  }, []);
  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => setNotice(""), 5_000);
    return () => clearTimeout(timer);
  }, [notice]);
  const [busy, setBusy] = useState(false);
  const refresh = () => {
    void cache.invalidateQueries({ queryKey: ["dashboard"] });
  };
  function clearUnreservedFilter() {
    if (view === "work" && workspaceReservationFilter === "unreserved") {
      setWorkspaceReservationFilter("");
    }
  }
  async function refreshDashboard() {
    setManualRefreshing(true);
    try {
      await unwrap(
        rpc.refreshGitState({ headers: headers(), input: { force: true } }),
      );
      // Only queries on screen refetch, so the session lists cost nothing
      // on other views.
      await Promise.all([
        cache.invalidateQueries({ queryKey: ["dashboard"] }),
        cache.invalidateQueries({ queryKey: ["linear-teams"] }),
        cache.invalidateQueries({ queryKey: ["tmux-sessions"] }),
        cache.invalidateQueries({ queryKey: workspaceSessionsKey }),
      ]);
    } catch (error) {
      setNotice(
        error instanceof Error
          ? error.message
          : "Could not refresh the workspace",
      );
    } finally {
      setManualRefreshing(false);
    }
  }
  const run = async (fn: () => Promise<unknown>, message = "Updated") => {
    setBusy(true);
    setNotice("");
    try {
      await fn();
      setNotice(message);
      refresh();
    } catch (e) {
      setNotice(e instanceof Error ? e.message : "Action failed");
    } finally {
      setBusy(false);
    }
  };
  const d = query.data;
  const idleTimeoutMinutes = d?.session.idle_effective_minutes;
  useEffect(() => {
    if (typeof idleTimeoutMinutes === "number")
      setIdleTimeoutMinutes(idleTimeoutMinutes);
  }, [idleTimeoutMinutes]);
  // A row's PR health is its PR's report, keyed by URL, whether or not the
  // checkout holds a work item. DOM ids use the work item's id when there is one.
  const rowSubject = (
    dir: Dashboard["checkouts"][number],
    item: WorkItem | undefined,
    prUrl?: string | null,
  ) =>
    reviewSubject(
      item?.id ?? dir.id,
      prUrl
        ? d?.prReports.find((report) => report.url === prUrl.toLowerCase())
        : undefined,
    );
  useEffect(() => {
    if (view !== "work" || !d) return;
    const frame = requestAnimationFrame(() =>
      scrollToWorkspaceCheckout(workspaceHash),
    );
    return () => cancelAnimationFrame(frame);
  }, [workspaceHash, workspaceVisit, view, workspaceLayout, !!d]);
  // Scrolls to the Checkouts row a link asked for. Filters that hide the
  // row are lifted for this visit so it shows.
  useEffect(() => {
    if (view !== "checkouts" || !checkoutsTarget || !d) return;
    const frame = requestAnimationFrame(() => {
      const hash = `#checkouts-checkout-${checkoutsTarget}`;
      if (document.getElementById(hash.slice(1))) {
        scrollToWorkspaceCheckout(hash);
        setCheckoutsTarget(null);
      } else if (
        checkoutsNameFilter ||
        checkoutsTicketFilter ||
        checkoutsDescriptionFilter ||
        checkoutsPrFilter ||
        checkoutsBranchFilter ||
        checkoutsRepositoryFilter ||
        checkoutsReservationFilter ||
        checkoutsGitFilter ||
        checkoutsStatusFilter
      ) {
        checkoutsFilters.lift();
      } else {
        setCheckoutsTarget(null);
      }
    });
    return () => cancelAnimationFrame(frame);
  }, [
    view,
    checkoutsTarget,
    checkoutsTab,
    !!d,
    checkoutsNameFilter,
    checkoutsTicketFilter,
    checkoutsDescriptionFilter,
    checkoutsPrFilter,
    checkoutsBranchFilter,
    checkoutsRepositoryFilter,
    checkoutsReservationFilter,
    checkoutsGitFilter,
    checkoutsStatusFilter,
  ]);
  useEffect(() => {
    const count = query.data?.ticketPage.count;
    if (
      !query.isPlaceholderData &&
      count != null &&
      offset > 0 &&
      offset >= count
    ) {
      setOffset(Math.max(0, Math.ceil(count / 25) - 1) * 25);
    }
  }, [query.data?.ticketPage.count, query.isPlaceholderData, offset]);
  const descriptionTicket = d?.tickets.find(
    (t) => t.id === descriptionTicketId,
  );
  // Shows a tracked ticket by filtering the tracked tickets table to it.
  const showTrackedTicket = (identifier: string) =>
    navigate(ticketRowPath(identifier));
  // A /tickets/<identifier> link starts its filtered table on the first page.
  useEffect(() => {
    if (linkedTicket) setOffset(0);
  }, [here]);
  // The Pull Requests row a /pull-requests/<checkout id> path asks for,
  // until it is shown. Filters that hide the row are lifted for this visit.
  const [pullRequestTarget, setPullRequestTarget] = useState<string | null>(
    null,
  );
  useEffect(() => {
    if (route.view === "pullRequests" && route.checkoutId)
      setPullRequestTarget(route.checkoutId);
  }, [here]);
  const pullRequestFilters = [
    pullRequestsNumberFilter,
    pullRequestsTextFilter,
    pullRequestsTicketFilter,
    pullRequestsCheckoutFilter,
    pullRequestsBranchFilter,
    pullRequestsRepositoryFilter,
    pullRequestsGitFilter,
    pullRequestsStatusFilter,
  ];
  useEffect(() => {
    if (view !== "pullRequests" || !pullRequestTarget || !d) return;
    const frame = requestAnimationFrame(() => {
      const hash = `#pull-request-row-${pullRequestTarget}`;
      if (document.getElementById(hash.slice(1))) {
        scrollToWorkspaceCheckout(hash);
        setPullRequestTarget(null);
      } else if (pullRequestFilters.some(Boolean)) {
        pullRequestsFilters.lift();
      } else {
        setPullRequestTarget(null);
      }
    });
    return () => cancelAnimationFrame(frame);
  }, [view, pullRequestTarget, !!d, ...pullRequestFilters]);
  const ticketItems = (t: Ticket) =>
    d?.items.filter(
      (i) =>
        i.ticketId === t.id ||
        i.additionalTickets.some((ticket) => ticket.id === t.id),
    ) || [];
  const ticketHasReservations = (ticket: Ticket) => {
    const itemIds = new Set(ticketItems(ticket).map((item) => item.id));
    return (
      d?.reservations.some((reservation) =>
        itemIds.has(reservation.workItemId),
      ) ?? false
    );
  };
  const deleteTicket = (ticket: Ticket) =>
    setDialog({
      title: `Delete ${ticket.identifier}?`,
      description:
        "This permanently deletes the ticket from the application and its unshared local workflow records. The Linear issue is unchanged. Tickets with current or past reservations cannot be deleted.",
      submit: "Delete ticket",
      onSubmit: async () => {
        await unwrap(
          rpc.deleteTicket({
            headers: headers(),
            input: { ticketId: ticket.id },
          }),
        );
        await cache.invalidateQueries({ queryKey: ["ticket-search"] });
        setNotice("Ticket deleted");
      },
    });
  const filtered = d?.ticketPage.results || [];
  const reservedCheckouts = (ticket: Ticket) => {
    const itemIds = new Set(ticketItems(ticket).map((item) => item.id));
    const checkoutIds = new Set(
      d?.reservations
        .filter(
          (reservation) =>
            !reservation.releasedAt && itemIds.has(reservation.workItemId),
        )
        .map((reservation) => reservation.checkoutId),
    );
    return (
      d?.checkouts.filter((checkout) => checkoutIds.has(checkout.id)) || []
    ).sort((left, right) =>
      (
        left.title ||
        left.path.split("/").filter(Boolean).at(-1) ||
        left.path
      ).localeCompare(
        right.title ||
          right.path.split("/").filter(Boolean).at(-1) ||
          right.path,
        undefined,
        { sensitivity: "base" },
      ),
    );
  };
  const openTicketWorkspace = (identifier: string) => {
    go({ view: "work", ticket: identifier });
    window.scrollTo({ top: 0, left: 0, behavior: "instant" });
  };
  const ticketSortHeader = (key: TicketSortKey, label: string) => {
    const index = ticketSorts.findIndex((sort) => sort.key === key);
    const sort = ticketSorts[index];
    return (
      <button
        id={
          key === "checkout"
            ? "sort-tickets-reserved-checkout"
            : `sort-tickets-${key}`
        }
        className="quiet small"
        title="Click to sort. Shift-click to add or change a secondary sort."
        aria-label={`Sort by ${label}${sort ? `, ${sort.descending ? "descending" : "ascending"}, order ${index + 1}` : ""}`}
        onClick={(event) => {
          setTicketSorts((current) =>
            toggleCheckoutSort(current, key, event.shiftKey),
          );
          setOffset(0);
        }}
      >
        {label}
        {sort && (
          <span className="sort-precedence">
            {sort.descending ? "↓" : "↑"}
            {index + 1}
          </span>
        )}
      </button>
    );
  };
  const ticketAriaSort = (key: string) => {
    const index = ticketSorts.findIndex((sort) => sort.key === key);
    if (index < 0) return "none";
    if (index > 0) return "other";
    return ticketSorts[0].descending ? "descending" : "ascending";
  };
  const archiveTicket = (ticket: Ticket) =>
    void run(
      () =>
        unwrap(
          rpc.setTicketArchived({
            headers: headers(),
            identity: ticket.id,
            input: { archived: !ticket.archived },
          }),
        ),
      ticket.archived ? "Ticket unarchived" : "Ticket archived",
    );
  // One row per reserved checkout, or one row for a ticket without any.
  type TicketRow = {
    ticket: Ticket;
    checkout: Dashboard["checkouts"][number] | null;
    first: boolean;
    last: boolean;
  };
  const ticketRows = filtered.flatMap((ticket): TicketRow[] => {
    const checkouts = reservedCheckouts(ticket);
    return checkouts.length
      ? checkouts.map((checkout, index) => ({
          ticket,
          checkout,
          first: index === 0,
          last: index === checkouts.length - 1,
        }))
      : [{ ticket, checkout: null, first: true, last: true }];
  });
  const columns: {
    id: string;
    header: React.ReactNode;
    cell: (row: TicketRow) => React.ReactNode;
  }[] = [
    {
      id: "actions",
      header: "Actions",
      cell: (row) => {
        const checkout = row.checkout;
        const reservation =
          checkout &&
          d?.reservations.find(
            (r) => r.checkoutId === checkout.id && !r.releasedAt,
          );
        const item = d?.items.find((i) => i.id === reservation?.workItemId);
        return (
          <div className="stack-tight">
            {/* A ticket with several checkouts spans several rows; its own
                actions sit on the first. */}
            {row.first && (
              <div className="actions">
                <button
                  id={`archive-ticket-${row.ticket.id}`}
                  type="button"
                  className="secondary small"
                  aria-busy={busy}
                  disabled={busy}
                  aria-label={`${row.ticket.archived ? "Unarchive" : "Archive"} ${row.ticket.identifier}`}
                  onClick={() => archiveTicket(row.ticket)}
                >
                  {row.ticket.archived ? "Unarchive" : "Archive"}
                </button>
                <IconButton
                  id={`delete-ticket-${row.ticket.id}`}
                  icon="hero-trash"
                  danger
                  label={`Delete ${row.ticket.identifier}`}
                  tooltip={
                    ticketHasReservations(row.ticket)
                      ? "Tickets with current or past reservations cannot be deleted"
                      : `Delete ${row.ticket.identifier} from the application`
                  }
                  busy={busy}
                  disabled={busy || ticketHasReservations(row.ticket)}
                  onClick={() => deleteTicket(row.ticket)}
                />
                {historyButton(
                  `ticket-${row.ticket.id}`,
                  ticketItemIds(row.ticket),
                  row.ticket.identifier,
                )}
              </div>
            )}
            {checkout && (
              <AgentActions
                checkout={checkout}
                ticket={d?.tickets.find((t) => t.id === item?.ticketId)}
                workItemId={item?.id}
                repository={
                  d?.repositories.find((r) => r.id === checkout.repositoryId)
                    ?.name || ""
                }
                disabled={
                  !checkout.available || item?.preparation === "running"
                }
                onUnreserve={item ? () => unreserveCheckout(item) : undefined}
              />
            )}
          </div>
        );
      },
    },
    {
      id: "identifier",
      header: ticketSortHeader("identifier", "ID"),
      cell: (row) => (
        <TicketLink
          ticket={row.ticket}
          icon
          to={routePath({ view: "work", ticket: row.ticket.identifier })}
        />
      ),
    },
    {
      id: "archived",
      header: ticketSortHeader("archived", "Archived"),
      cell: (row) =>
        row.ticket.archived ? (
          <span
            className="hero-check size-4"
            role="img"
            aria-label="Archived"
          />
        ) : null,
    },
    {
      id: "title",
      header: ticketSortHeader("title", "Title"),
      cell: (row) => (
        <span
          className="ticket-name"
          title={
            row.ticket.title.length > TICKET_NAME_MAX_LENGTH
              ? row.ticket.title
              : undefined
          }
        >
          {row.ticket.title.length > TICKET_NAME_MAX_LENGTH
            ? `${row.ticket.title.slice(0, TICKET_NAME_MAX_LENGTH)}…`
            : row.ticket.title}
        </span>
      ),
    },
    {
      id: "linear_created_at",
      header: ticketSortHeader("linear_created_at", "Created"),
      cell: (row) =>
        row.ticket.linearCreatedAt ? (
          date(row.ticket.linearCreatedAt)
        ) : (
          <span className="muted">Unknown</span>
        ),
    },
    {
      id: "description",
      header: "Description",
      cell: (row) =>
        row.first && (
          <IconButton
            id={`view-ticket-description-${row.ticket.id}`}
            icon="hero-eye"
            label={`View the description of ${row.ticket.identifier}`}
            tooltip={
              row.ticket.description
                ? "View description"
                : "View ticket (no description)"
            }
            onClick={() => setDescriptionTicketId(row.ticket.id)}
          />
        ),
    },
    {
      id: "checkout",
      header: ticketSortHeader("checkout", "Checkout"),
      cell: (row) => {
        const checkout = row.checkout;
        return checkout ? (
          <span className="external-link-actions">
            <a
              id={`ticket-checkout-${row.ticket.id}-${checkout.id}`}
              href={checkoutRowPath(checkout.id)}
              onClick={(event) => openCheckoutRow(event, checkout.id)}
              className="ticket-link ticket-checkout-link"
              data-tooltip={`${checkout.path}\n${CHECKOUTS_ROW_HINT}`}
              aria-label={`View ${checkout.title || checkout.path} in Checkouts for ${row.ticket.identifier}`}
            >
              <LinkIcon kind="checkout" />
              <strong>
                {checkout.title ||
                  checkout.path.split("/").filter(Boolean).at(-1) ||
                  checkout.path}
              </strong>
            </a>
            <CopyIconButton
              text={checkout.path}
              label={`Copy path of ${checkout.title || checkout.path}`}
              tooltip="Copy full path"
            />
          </span>
        ) : (
          <button
            id={`choose-ticket-checkout-${row.ticket.id}`}
            type="button"
            className="ticket-link"
            onClick={() => attach(row.ticket)}
          >
            Choose a repository or checkout
          </button>
        );
      },
    },
    {
      id: "comment",
      header: "Checkout notes",
      cell: (row) =>
        row.checkout && (
          <CheckoutCommentCell
            id={`ticket-comment-${row.ticket.id}-${row.checkout.id}`}
            checkoutId={row.checkout.id}
            comment={row.checkout.comment}
            wrap
          />
        ),
    },
    {
      id: "pull_request",
      header: "Pull request",
      cell: (row) => {
        const checkout = row.checkout;
        if (checkout) {
          // As in Workspace: the checkout's PR, else its work item's PR on
          // the checkout's branch.
          const reservation = d?.reservations.find(
            (r) => r.checkoutId === checkout.id && !r.releasedAt,
          );
          const pr = d?.prs.find(
            (pr) =>
              pr.workItemId === reservation?.workItemId &&
              pr.head === checkout.branch,
          );
          return checkout.prUrl ? (
            <PullRequestLink
              href={checkout.prUrl}
              title={checkout.prTitle}
              icon
            >
              #{checkout.prNumber}
            </PullRequestLink>
          ) : pr ? (
            <PullRequestLink href={pr.url} title={pr.title} icon>
              #{pr.number}
            </PullRequestLink>
          ) : (
            <span className="muted">No PR</span>
          );
        }
        // A ticket without a checkout shows its work items' PRs, if any.
        const itemIds = new Set(ticketItems(row.ticket).map((item) => item.id));
        const prs = d?.prs.filter((pr) => itemIds.has(pr.workItemId)) ?? [];
        return prs.length ? (
          <div className="stack-tight">
            {prs.map((pr) => (
              <PullRequestLink key={pr.url} href={pr.url} title={pr.title} icon>
                #{pr.number}
              </PullRequestLink>
            ))}
          </div>
        ) : null;
      },
    },
    {
      id: "linear_status",
      header: ticketSortHeader("linear_status", "Status"),
      cell: (row) => <Badge>{row.ticket.linearStatus || "Unknown"}</Badge>,
    },
    {
      id: "assignee",
      header: ticketSortHeader("assignee", "Assignee"),
      cell: (row) => row.ticket.assignee,
    },
    {
      id: "cycle",
      header: ticketSortHeader("cycle", "Cycle"),
      cell: (row) => row.ticket.cycle,
    },
  ];
  const configure = () =>
    setDialog({
      title: "Linear OAuth app settings",
      description: `Register a Linear OAuth application with callback ${location.origin}/integrations/linear/callback. Credentials are encrypted locally using AshCloak. The client settings are shared by this local app. Each signed-in user connects their own Linear account.`,
      fields: [
        { name: "clientId", label: "OAuth client ID" },
        {
          name: "clientSecret",
          label: "OAuth client secret",
          type: "password",
        },
      ],
      submit: "Save encrypted credentials",
      onSubmit: (v) =>
        unwrap(
          rpc.configureLinear({
            headers: headers(),
            input: { clientId: v.clientId, clientSecret: v.clientSecret },
          }),
        ),
    });
  // Lists the branch's PRs so the user can choose one when several match it.
  const choosePullRequest = (
    target: { workItemId: string } | { checkoutId: string },
    title: string,
    current?: number | null,
  ) =>
    run(async () => {
      // Map results keep the server's snake_case keys.
      const { pull_requests } = (await unwrap(
        rpc.branchPullRequests({ headers: headers(), input: target }),
      )) as { pull_requests: unknown[] };
      const prs = pull_requests as {
        number: number;
        title: string;
        state: string;
        isDraft: boolean;
        updatedAt: string;
      }[];
      if (!prs.length && "checkoutId" in target)
        throw new Error("No PRs match this checkout's branch.");
      const save = (number: number) =>
        unwrap(
          "workItemId" in target
            ? rpc.linkPullRequest({
                headers: headers(),
                input: { workItemId: target.workItemId, number },
              })
            : rpc.chooseCheckoutPullRequest({
                headers: headers(),
                input: { checkoutId: target.checkoutId, number },
              }),
        );
      setDialog({
        title,
        description: prs.length
          ? "Several PRs can share a branch. Choose the one to track."
          : "No PRs match this branch. Enter a PR number to link.",
        fields: [
          prs.length
            ? {
                name: "number",
                label: "Pull request",
                type: "radio",
                value: current ? String(current) : undefined,
                options: prs.map((pr) => ({
                  value: String(pr.number),
                  label: `#${pr.number} · ${pr.isDraft && pr.state === "OPEN" ? "DRAFT" : pr.state} · ${pr.title} · updated ${formatDate(pr.updatedAt)}`,
                })),
              }
            : { name: "number", label: "Pull request number", type: "number" },
        ],
        submit: "Use this PR",
        onSubmit: (v) => save(Number(v.number)),
      });
    }, "Choose a PR");
  const configureWorkspace = (current: string | null | undefined) =>
    setDialog({
      title: "Linear workspace",
      description:
        "The slug in your Linear URLs, such as acme in linear.app/acme. Ticket IDs minions hasn't fetched from Linear link there; without it they stay plain text. You can paste any Linear URL from the workspace. Leave blank to clear.",
      fields: [
        {
          name: "workspace",
          label: "Workspace slug",
          value: current ?? "",
          maxLength: 200,
        },
      ],
      submit: "Save workspace",
      onSubmit: (v) =>
        unwrap(
          rpc.configureLinearWorkspace({
            headers: headers(),
            input: { workspace: v.workspace ?? "" },
          }),
        ),
    });
  const configureApiKey = () =>
    setDialog({
      title: "Use a personal API key",
      description:
        "Create a personal API key in Linear’s Settings → Security & access with Read permission. This key is encrypted and saved only for your user. Saving a valid key switches your connection to API key authentication.",
      fields: [{ name: "apiKey", label: "Personal API key", type: "password" }],
      submit: "Verify & save key",
      onSubmit: (v) =>
        unwrap(
          rpc.configureLinearApiKey({
            headers: headers(),
            input: { apiKey: v.apiKey },
          }),
        ),
    });
  const addRoot = () => setShowScanRootPicker(true);
  const attach = (ticket: Ticket) => setWorkspaceTicket(ticket);
  function changeStatus(item: WorkItem, target: string) {
    if (!target || target === item.status) return;
    void run(
      () =>
        unwrap(
          rpc.transition({
            headers: headers(),
            input: {
              workItemId: item.id,
              expectedStatus: item.status,
              target,
            },
          }),
        ),
      "Status updated",
    );
  }
  function editProfile() {
    if (!d) return;
    const idleDefault: number = d.session.idle_settings.default_idle_minutes;
    const idleMax: number = d.session.idle_settings.max_idle_minutes;
    setDialog({
      title: "Edit profile",
      description:
        "Your avatar uses the first letters of your first and last names.",
      fields: [
        {
          name: "firstName",
          label: "First name",
          value: d.session.first_name || "",
        },
        {
          name: "lastName",
          label: "Last name",
          value: d.session.last_name || "",
        },
        {
          name: "idleTimeoutMinutes",
          label: "Sign out after inactivity",
          value:
            d.session.idle_timeout_minutes == null
              ? "default"
              : String(d.session.idle_timeout_minutes),
          options: idleTimeoutOptions(
            idleDefault,
            idleMax,
            d.session.idle_timeout_minutes ?? null,
          ),
          warning: (value) => idleTimeoutWarning(value, idleDefault),
        },
      ],
      submit: "Save profile",
      onSubmit: async (values) => {
        const saved = await unwrap(
          rpc.updateUserProfile({
            headers: headers(),
            input: {
              firstName: values.firstName.trim(),
              lastName: values.lastName.trim(),
              idleTimeoutMinutes:
                values.idleTimeoutMinutes === "default"
                  ? null
                  : Number(values.idleTimeoutMinutes),
            },
          }),
        );
        setIdleTimeoutMinutes(saved.idle_effective_minutes as number);
        return saved;
      },
    });
  }
  function pullRequestsPanel() {
    if (!d) return null;
    const repositoriesById = new Map(
      d.repositories.map((repository) => [repository.id, repository]),
    );
    const checkoutName = (dir: Dashboard["checkouts"][number]) =>
      dir.title || dir.path.split("/").filter(Boolean).at(-1) || dir.path;
    // One row per checkout with a PR: its own, or its work item's on that branch.
    const rows = d.checkouts.flatMap((dir) => {
      const reservation = d.reservations.find(
        (r) => r.checkoutId === dir.id && !r.releasedAt,
      );
      const item = d.items.find((i) => i.id === reservation?.workItemId);
      const ticket = d.tickets.find((t) => t.id === item?.ticketId);
      // The primary ticket first, then the work item's other tickets.
      const tickets = [
        ...(ticket ? [ticket] : []),
        ...(item?.additionalTickets || []).filter((t) => t.id !== ticket?.id),
      ];
      const pr = d.prs.find(
        (pr) => pr.workItemId === item?.id && pr.head === dir.branch,
      );
      const url = dir.prUrl || pr?.url;
      if (!url) return [];
      const number = dir.prUrl ? dir.prNumber : pr?.number;
      const title = (dir.prUrl ? dir.prTitle : pr?.title) || null;
      const state = dir.prUrl
        ? dir.prError
          ? null
          : dir.prState
        : pr?.error
          ? null
          : pr?.state;
      const draft = dir.prUrl ? dir.prDraft : pr?.draft;
      const headSha = pr?.url === url ? pr?.headSha : null;
      const health = rowSubject(dir, item, url);
      const checks = checksPassed(health, url, headSha);
      const conflicts = hasMergeConflicts(health, url, headSha, state);
      const approval = checkoutApprovalState(dir);
      return [
        {
          dir,
          item,
          ticket,
          tickets,
          url,
          number,
          title,
          body: dir.prUrl ? dir.prBody : null,
          state,
          draft,
          headSha,
          health,
          values: {
            number: number ?? null,
            title,
            checkout: checkoutName(dir),
            branch: dir.branch || null,
            gitStatus: gitStatusRank(dir),
            status: checkoutPrStatus(dir, pr),
            ticket: tickets[0] ? ticketSortKey(tickets[0]) : null,
            repository:
              repositoriesById.get(dir.repositoryId || "")?.name || null,
            approval: approval
              ? ["approved", "awaiting", "none", "changes"].indexOf(approval)
              : null,
            checks: checks === null ? null : checks ? 0 : 1,
            conflicts: conflicts === null ? null : conflicts ? 1 : 0,
          },
        },
      ];
    });
    const numberFilter = pullRequestsNumberFilter.trim().replace(/^#/, "");
    const textFilter = pullRequestsTextFilter.trim().toLowerCase();
    const ticketFilter = pullRequestsTicketFilter.trim().toLowerCase();
    const nameFilter = pullRequestsCheckoutFilter.trim().toLowerCase();
    const branchFilter = pullRequestsBranchFilter.trim().toLowerCase();
    // A saved value that is no longer a choice is ignored.
    const gitFilter = knownGitFilter(pullRequestsGitFilter);
    const prStatusFilter = prStatusFilterOptions.some(
      (option) => option.value === pullRequestsStatusFilter,
    )
      ? pullRequestsStatusFilter
      : "";
    const repositoryNames = [
      ...new Set(rows.flatMap((row) => row.values.repository || [])),
    ].sort((a, b) => a.localeCompare(b));
    // A saved repository with no PRs left is ignored.
    const repositoryFilter = repositoryNames.includes(
      pullRequestsRepositoryFilter,
    )
      ? pullRequestsRepositoryFilter
      : "";
    const filtered = rows
      .filter(
        (row) =>
          !numberFilter ||
          (row.number != null && String(row.number).includes(numberFilter)),
      )
      .filter(
        (row) =>
          !textFilter ||
          [row.title, row.body].some((text) =>
            text?.toLowerCase().includes(textFilter),
          ),
      )
      .filter(
        (row) =>
          !ticketFilter ||
          row.tickets.some((ticket) =>
            ticket.identifier.toLowerCase().includes(ticketFilter),
          ),
      )
      .filter(
        (row) =>
          !nameFilter || row.values.checkout.toLowerCase().includes(nameFilter),
      )
      .filter(
        (row) =>
          !branchFilter ||
          !!row.values.branch?.toLowerCase().includes(branchFilter),
      )
      .filter(
        (row) =>
          !repositoryFilter || row.values.repository === repositoryFilter,
      )
      .filter((row) => matchesGitFilter(row.dir, gitFilter))
      .filter((row) =>
        matchesPrStatusFilter(row.dir, row.values.status, prStatusFilter),
      )
      .sort(
        (a, b) =>
          compareColumns(a.values, b.values, pullRequestSorts) ||
          a.dir.path.localeCompare(b.dir.path, undefined, { numeric: true }),
      );
    const sortHeader = (key: PullRequestSortKey, label: string) => {
      const index = pullRequestSorts.findIndex((sort) => sort.key === key);
      const sort = pullRequestSorts[index];
      return (
        <th
          aria-sort={
            index < 0
              ? "none"
              : index > 0
                ? "other"
                : sort.descending
                  ? "descending"
                  : "ascending"
          }
        >
          <button
            id={`sort-pull-requests-${key}`}
            className="quiet small"
            title="Click to sort. Shift-click to add or change a secondary sort."
            aria-label={`Sort by ${label}${sort ? `, ${sort.descending ? "descending" : "ascending"}, order ${index + 1}` : ""}`}
            onClick={(event) =>
              setPullRequestSorts((current) =>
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
    const filtering = !!(
      numberFilter ||
      textFilter ||
      ticketFilter ||
      nameFilter ||
      branchFilter ||
      repositoryFilter ||
      gitFilter ||
      prStatusFilter
    );
    return (
      <section className="panel checkout-panel pull-requests-panel">
        <div className="toolbar toolbar-start">
          <h2>
            <RowCount
              shown={filtered.length}
              total={rows.length}
              filtering={!!filtering}
              noun="pull request"
            />
          </h2>
          <div className="filters">
            <FilterCountChip
              id="clear-pull-requests-filters"
              count={
                [
                  pullRequestsNumberFilter,
                  pullRequestsTextFilter,
                  pullRequestsTicketFilter,
                  pullRequestsCheckoutFilter,
                  pullRequestsBranchFilter,
                  repositoryFilter,
                  gitFilter,
                  prStatusFilter,
                ].filter(Boolean).length
              }
              clearLabel="Clear filters"
              onClear={() => {
                setPullRequestsNumberFilter("");
                setPullRequestsTextFilter("");
                setPullRequestsTicketFilter("");
                setPullRequestsCheckoutFilter("");
                setPullRequestsBranchFilter("");
                setPullRequestsRepositoryFilter("");
                setPullRequestsGitFilter("");
                setPullRequestsStatusFilter("");
              }}
            />
            <input
              id="pull-requests-number-filter"
              type="search"
              inputMode="numeric"
              aria-label="Filter by PR number"
              placeholder="Filter by PR #…"
              value={pullRequestsNumberFilter}
              onChange={(e) => setPullRequestsNumberFilter(e.target.value)}
            />
            <input
              id="pull-requests-text-filter"
              type="search"
              aria-label="Filter by PR title or description"
              placeholder="Filter by PR title or description…"
              value={pullRequestsTextFilter}
              onChange={(e) => setPullRequestsTextFilter(e.target.value)}
            />
            <input
              id="pull-requests-ticket-filter"
              type="search"
              aria-label="Filter by Linear ticket ID"
              placeholder="Filter by ticket ID…"
              value={pullRequestsTicketFilter}
              onChange={(e) => setPullRequestsTicketFilter(e.target.value)}
            />
            <input
              id="pull-requests-checkout-filter"
              type="search"
              aria-label="Filter by checkout name"
              placeholder="Filter by checkout name…"
              value={pullRequestsCheckoutFilter}
              onChange={(e) => setPullRequestsCheckoutFilter(e.target.value)}
            />
            <input
              id="pull-requests-branch-filter"
              type="search"
              aria-label="Filter by branch"
              placeholder="Filter by branch…"
              value={pullRequestsBranchFilter}
              onChange={(e) => setPullRequestsBranchFilter(e.target.value)}
            />
            <select
              id="pull-requests-repository-filter"
              aria-label="Filter by repository"
              value={repositoryFilter}
              onChange={(e) => setPullRequestsRepositoryFilter(e.target.value)}
            >
              <option value="">All repositories</option>
              {repositoryNames.map((name) => (
                <option key={name} value={name}>
                  {name}
                </option>
              ))}
            </select>
            <WorkspaceChoiceFilter
              idPrefix="pull-requests"
              field="git"
              label="Git status"
              value={gitFilter}
              onChange={setPullRequestsGitFilter}
              options={gitStatusFilterOptions}
              multiple
            />
            <WorkspaceChoiceFilter
              idPrefix="pull-requests"
              field="pr-status"
              label="Status"
              value={prStatusFilter}
              onChange={setPullRequestsStatusFilter}
              // Every row here has a PR.
              options={prStatusFilterOptions.filter(
                (option) => option.value !== "No PR",
              )}
            />
          </div>
        </div>
        <JumpToFilters id="pull-requests-jump-to-filters" />
        <CheckoutJumpBar
          checkouts={filtered.map((row) => ({
            anchor: `pull-request-row-${row.dir.id}`,
            label: row.values.checkout,
          }))}
        />
        {filtered.length ? (
          <TableScroll>
            <table id="pull-requests-table">
              <thead>
                <tr className="table-reset-sorting-row">
                  <th colSpan={14}>
                    {pullRequestSorts.length > 0 && (
                      <button
                        id="reset-pull-requests-sorting"
                        type="button"
                        className="secondary small"
                        onClick={() => setPullRequestSorts([])}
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
                  <th className="checkout-actions-cell">Actions</th>
                  {sortHeader("number", "Pull request")}
                  {sortHeader("title", "Title")}
                  {sortHeader("checkout", "Checkout")}
                  <th>Checkout notes</th>
                  {sortHeader("ticket", "Tickets")}
                  {sortHeader("branch", "Branch")}
                  {sortHeader("gitStatus", "Git status")}
                  {sortHeader("status", "Status")}
                  {sortHeader("approval", "Approvals")}
                  <th title="Current GitHub approvers and approval dates">
                    Approved by
                  </th>
                  {sortHeader("checks", "Checks passed")}
                  {sortHeader("conflicts", "Merge conflicts")}
                  <th>Assessment</th>
                </tr>
              </thead>
              <tbody>
                {filtered.map((row) => (
                  <React.Fragment key={row.dir.id}>
                    <tr
                      id={`pull-request-row-${row.dir.id}`}
                      className="linked-row"
                      tabIndex={-1}
                    >
                      {/* The Checkouts table's actions menu. */}
                      <td className="checkout-actions-cell">
                        <div className="stack-tight checkout-actions">
                          {historyButton(
                            `pull-request-${row.dir.id}`,
                            pullRequestItemIds(row.dir, row.url),
                            `pull request #${row.number}`,
                          )}
                          <AgentActions
                            checkout={row.dir}
                            ticket={row.ticket}
                            workItemId={row.item?.id}
                            repository={row.values.repository || ""}
                            disabled={
                              !row.dir.available ||
                              row.item?.preparation === "running"
                            }
                            onReserve={
                              !row.item &&
                              row.dir.available &&
                              row.dir.repositoryId
                                ? () => setReserveCheckout(row.dir)
                                : undefined
                            }
                            onUnreserve={
                              row.item
                                ? () => unreserveCheckout(row.item!)
                                : undefined
                            }
                          />
                        </div>
                      </td>
                      <td>
                        <PullRequestLink
                          href={row.url}
                          title={row.title}
                          icon
                          to={routePath({
                            view: "work",
                            checkoutId: row.dir.id,
                          })}
                        >
                          #{row.number}
                        </PullRequestLink>
                      </td>
                      <td className="pull-request-title-cell">
                        {row.title || <span className="muted">—</span>}
                      </td>
                      <td>
                        <span className="external-link-actions">
                          <a
                            id={`pull-request-checkout-${row.dir.id}`}
                            href={checkoutRowPath(row.dir.id)}
                            onClick={(event) =>
                              openCheckoutRow(event, row.dir.id)
                            }
                            className="ticket-link ticket-checkout-link"
                            data-tooltip={`${row.dir.path}\n${CHECKOUTS_ROW_HINT}`}
                            aria-label={`View ${row.values.checkout} in Checkouts`}
                          >
                            <LinkIcon kind="checkout" />
                            <strong>{row.values.checkout}</strong>
                          </a>
                          <CopyIconButton
                            text={row.dir.path}
                            label={`Copy path of ${row.values.checkout}`}
                            tooltip="Copy full path"
                          />
                        </span>
                      </td>
                      <td>
                        <CheckoutCommentCell
                          id={`pull-request-comment-${row.dir.id}`}
                          checkoutId={row.dir.id}
                          comment={row.dir.comment}
                          wrap
                        />
                      </td>
                      <td>
                        {row.tickets.length ? (
                          <div className="stack-tight">
                            {row.tickets.map((ticket) => (
                              <TicketLink
                                key={ticket.id}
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
                        {row.dir.repositoryId && row.dir.branch ? (
                          <IconLabeled kind="branch">
                            <BranchName
                              branch={row.dir.branch}
                              repositoryId={row.dir.repositoryId}
                              checkoutId={row.dir.id}
                            />
                          </IconLabeled>
                        ) : (
                          <span className="muted">—</span>
                        )}
                      </td>
                      <td>
                        <GitStatus checkout={row.dir} />
                      </td>
                      <td>
                        <PRStatus state={row.state} draft={row.draft} />
                      </td>
                      <td className="pr-approval-cell">
                        <PRApproval
                          checkout={row.dir}
                          reviewCheck={row.health}
                        />
                      </td>
                      <td className="reviewed-by-cell">
                        <ApprovedBy checkout={row.dir} />
                      </td>
                      <td>
                        <ChecksPassed
                          item={row.health}
                          prUrl={row.url}
                          headSha={row.headSha}
                        />
                      </td>
                      <td>
                        <MergeConflicts
                          item={row.health}
                          prUrl={row.url}
                          prState={row.state}
                          headSha={row.headSha}
                        />
                      </td>
                      <td className="review-check-cell">
                        <ReviewAnalysis
                          key={`analysis-${row.health.id}`}
                          item={row.health}
                          context={{
                            checkout: row.dir,
                            ticket: row.ticket,
                            prUrl: row.url,
                          }}
                          prUrl={row.url}
                          reviewDecision={
                            !row.dir.prError && row.dir.prApprovalSyncedAt
                              ? row.dir.prReviewDecision
                              : null
                          }
                          headSha={row.headSha}
                        />
                        <ReviewCheckCell
                          key={row.health.id}
                          item={row.health}
                          // The work item's PR is the one shown only on its
                          // branch; otherwise the row checks the checkout's PR.
                          target={
                            row.item && row.item.branch === row.dir.branch
                              ? { workItemId: row.item.id }
                              : { checkoutId: row.dir.id }
                          }
                          context={{
                            checkout: row.dir,
                            ticket: row.ticket,
                            prUrl: row.url,
                          }}
                          reviewDecision={
                            !row.dir.prError && row.dir.prApprovalSyncedAt
                              ? row.dir.prReviewDecision
                              : null
                          }
                        />
                      </td>
                    </tr>
                    {historyOpen(`pull-request-${row.dir.id}`) && (
                      <tr>
                        <td className="checkout-detail-cell" colSpan={14}>
                          {workItemHistory(
                            pullRequestItemIds(row.dir, row.url),
                            "Work items associated with this pull request",
                            "Each work item’s history follows it across checkouts.",
                          )}
                        </td>
                      </tr>
                    )}
                  </React.Fragment>
                ))}
              </tbody>
            </table>
          </TableScroll>
        ) : (
          <p className="muted" id="pull-requests-empty">
            {rows.length
              ? "No pull requests match these filters."
              : "No checkouts have a pull request."}
          </p>
        )}
      </section>
    );
  }
  function checkoutPanel() {
    if (!d) return null;
    const itemsByCheckout = new Map(
      d.reservations
        .filter((r) => !r.releasedAt)
        .map((reservation) => [
          reservation.checkoutId,
          d.items.find((item) => item.id === reservation.workItemId),
        ]),
    );
    const ticketsById = new Map(d.tickets.map((ticket) => [ticket.id, ticket]));
    const checkoutName = (dir: Dashboard["checkouts"][number]) =>
      dir.title || dir.path.split("/").filter(Boolean).at(-1) || dir.path;
    const scanRootPaths = d.roots
      .map((root) => root.path.replace(/\/+$/, "") || "/")
      .sort((left, right) => right.length - left.length);
    const checkoutRoot = (dir: Dashboard["checkouts"][number]) =>
      scanRootPaths.find(
        (root) =>
          dir.path === root ||
          dir.path.startsWith(root === "/" ? "/" : `${root}/`),
      ) || null;
    const repositoriesById = new Map(
      d.repositories.map((repository) => [repository.id, repository]),
    );
    const valuesFor = (dir: Dashboard["checkouts"][number]) => {
      const item = itemsByCheckout.get(dir.id);
      return {
        priority: item?.priority || null,
        approvals:
          dir.prUrl && !dir.prError && dir.prApprovalSyncedAt
            ? dir.prApprovals.length
            : null,
        gitStatus: gitStatusRank(dir),
        branch: (dir.repositoryId && dir.branch) || null,
        status:
          item && ticketsById.get(item.ticketId) && item.status in labels
            ? Object.keys(labels).indexOf(item.status)
            : null,
        reserved: view === "work" && !!item,
        checkout: checkoutName(dir),
        root: checkoutRoot(dir),
        repository: repositoriesById.get(dir.repositoryId || "")?.name || null,
        ticket:
          item && ticketsById.get(item.ticketId)
            ? ticketSortKey(ticketsById.get(item.ticketId)!)
            : null,
        path: dir.path,
      };
    };
    const activeSorts =
      view === "work"
        ? checkoutSorts
        : checkoutSorts.filter(
            (sort) =>
              sort.key === "ticket" ||
              sort.key === "checkout" ||
              sort.key === "root" ||
              sort.key === "repository" ||
              sort.key === "branch" ||
              sort.key === "gitStatus",
          );
    const nameFilter = (
      view === "work" ? checkoutNameFilter : checkoutsNameFilter
    )
      .trim()
      .toLowerCase();
    const workRepositoryNames = [
      ...new Set(
        d.items.flatMap((item) => {
          const name = repositoriesById.get(item.repositoryId || "")?.name;
          return name ? [name] : [];
        }),
      ),
    ].sort((a, b) => a.localeCompare(b));
    const checkoutsRepositoryNames = [
      ...new Set(
        d.checkouts.flatMap((dir) => {
          const name = repositoriesById.get(dir.repositoryId || "")?.name;
          return name ? [name] : [];
        }),
      ),
    ].sort((a, b) => a.localeCompare(b));
    // A saved repository that names no listed repository is ignored.
    const repositoryFilter =
      view === "work"
        ? workRepositoryNames.includes(workspaceRepositoryFilter)
          ? workspaceRepositoryFilter
          : ""
        : checkoutsRepositoryNames.includes(checkoutsRepositoryFilter)
          ? checkoutsRepositoryFilter
          : "";
    const ticketFilter = (
      view === "work" ? workspaceTicketFilter : checkoutsTicketFilter
    )
      .trim()
      .toLowerCase();
    const descriptionFilter = (
      view === "work" ? workspaceDescriptionFilter : checkoutsDescriptionFilter
    ).toLowerCase();
    const prFilter = (view === "work" ? workspacePrFilter : checkoutsPrFilter)
      .trim()
      .replace(/^#/, "");
    const branchFilter = (
      view === "work" ? workspaceBranchFilter : checkoutsBranchFilter
    )
      .trim()
      .toLowerCase();
    // A saved value that is no longer a choice is ignored.
    const reservationFilter = ["reserved", "unreserved"].includes(
      view === "work" ? workspaceReservationFilter : checkoutsReservationFilter,
    )
      ? view === "work"
        ? workspaceReservationFilter
        : checkoutsReservationFilter
      : "";
    const checksFilter = view === "work" ? workspaceChecksFilter : "";
    const approvalFilter = view === "work" ? workspaceApprovalFilter : "";
    const analysisFilter = view === "work" ? workspaceAnalysisFilter : "";
    const gitFilter = view === "work" ? workspaceGitFilter : checkoutsGitFilter;
    const prStatusFilter = view === "work" ? workspacePrStatusFilter : "";
    const conflictsFilter = view === "work" ? workspaceConflictsFilter : "";
    // Saved statuses that no longer exist are ignored.
    const statusFilter = (
      view === "work" ? workspaceStatusFilter : checkoutsStatusFilter
    )
      .split(",")
      .filter((status) => status in labels);
    const checkouts = d.checkouts
      .filter((dir) => checkoutName(dir).toLowerCase().includes(nameFilter))
      .filter(
        (dir) =>
          !reservationFilter ||
          !!itemsByCheckout.get(dir.id) === (reservationFilter === "reserved"),
      )
      .filter((dir) => {
        if (!repositoryFilter) return true;
        return (
          repositoriesById.get(dir.repositoryId || "")?.name ===
          repositoryFilter
        );
      })
      .filter((dir) => {
        if (!ticketFilter) return true;
        const item = itemsByCheckout.get(dir.id);
        if (!item) return false;
        const tickets = [
          ticketsById.get(item.ticketId),
          ...item.additionalTickets,
        ];
        return tickets.some((ticket) =>
          ticket?.identifier.toLowerCase().includes(ticketFilter),
        );
      })
      .filter((dir) => {
        if (!descriptionFilter) return true;
        const item = itemsByCheckout.get(dir.id);
        if (!item) return false;
        const tickets = [
          ticketsById.get(item.ticketId),
          ...item.additionalTickets,
        ];
        return tickets.some((ticket) =>
          [ticket?.title, ticket?.description].some((text) =>
            text?.toLowerCase().includes(descriptionFilter),
          ),
        );
      })
      .filter((dir) => {
        if (!prFilter) return true;
        const item = itemsByCheckout.get(dir.id);
        const pr = d.prs.find(
          (pr) => pr.workItemId === item?.id && pr.head === dir.branch,
        );
        const number = dir.prUrl ? dir.prNumber : pr?.number;
        return number != null && String(number).includes(prFilter);
      })
      .filter(
        (dir) =>
          !branchFilter ||
          (!!dir.repositoryId &&
            !!dir.branch?.toLowerCase().includes(branchFilter)),
      )
      .filter((dir) => {
        if (!checksFilter) return true;
        const item = itemsByCheckout.get(dir.id);
        const pr = d.prs.find(
          (pr) => pr.workItemId === item?.id && pr.head === dir.branch,
        );
        const prUrl = dir.prUrl || pr?.url;
        const passed = checksPassed(
          rowSubject(dir, item, prUrl),
          prUrl,
          pr?.url === prUrl ? pr?.headSha : null,
        );
        return passed === (checksFilter === "yes");
      })
      .filter(
        (dir) =>
          !approvalFilter || checkoutApprovalState(dir) === approvalFilter,
      )
      .filter((dir) => {
        if (!analysisFilter) return true;
        const item = itemsByCheckout.get(dir.id);
        const pr = d.prs.find(
          (pr) => pr.workItemId === item?.id && pr.head === dir.branch,
        );
        const prUrl = dir.prUrl || pr?.url;
        if (!prUrl) return false;
        return (
          reviewAnalysisTone(
            rowSubject(dir, item, prUrl),
            prUrl,
            pr?.url === prUrl ? pr?.headSha : null,
            !dir.prError && dir.prApprovalSyncedAt
              ? dir.prReviewDecision
              : null,
          ).tone === analysisFilter
        );
      })
      .filter((dir) => matchesGitFilter(dir, gitFilter))
      .filter((dir) => {
        if (!prStatusFilter) return true;
        const item = itemsByCheckout.get(dir.id);
        const pr = d.prs.find(
          (pr) => pr.workItemId === item?.id && pr.head === dir.branch,
        );
        return matchesPrStatusFilter(
          dir,
          checkoutPrStatus(dir, pr),
          prStatusFilter,
        );
      })
      .filter((dir) => {
        if (!conflictsFilter) return true;
        const item = itemsByCheckout.get(dir.id);
        const pr = d.prs.find(
          (pr) => pr.workItemId === item?.id && pr.head === dir.branch,
        );
        const prUrl = dir.prUrl || pr?.url;
        const conflicts = hasMergeConflicts(
          rowSubject(dir, item, prUrl),
          prUrl,
          pr?.url === prUrl ? pr?.headSha : null,
          dir.prUrl
            ? dir.prError
              ? null
              : dir.prState
            : pr?.error
              ? null
              : pr?.state,
        );
        return conflicts === (conflictsFilter === "yes");
      })
      .filter((dir) => {
        if (!statusFilter.length) return true;
        const item = itemsByCheckout.get(dir.id);
        return !!item && statusFilter.includes(item.status);
      })
      .sort((a, b) =>
        compareCheckouts(valuesFor(a), valuesFor(b), activeSorts),
      );
    const activeFilterCount = [
      nameFilter,
      repositoryFilter,
      ticketFilter,
      descriptionFilter,
      prFilter,
      branchFilter,
      reservationFilter,
      checksFilter,
      approvalFilter,
      analysisFilter,
      gitFilter,
      prStatusFilter,
      conflictsFilter,
      statusFilter.length > 0,
    ].filter(Boolean).length;
    const cards = view === "work" && workspaceLayout === "cards";
    // Sits with the column names: the table's sticky header, or the cards' sort bar.
    const layoutToggle = (
      <div
        className="workspace-layout-toggle"
        role="group"
        aria-label="Workspace view"
      >
        <button
          id="workspace-table-view"
          type="button"
          aria-pressed={workspaceLayout === "table"}
          aria-label="Table view"
          title="Table view"
          onClick={() => setWorkspaceLayout("table")}
        >
          <WorkspaceLayoutIcon layout="table" />
        </button>
        <button
          id="workspace-cards-view"
          type="button"
          aria-pressed={workspaceLayout === "cards"}
          aria-label="Cards view"
          title="Cards view"
          onClick={() => setWorkspaceLayout("cards")}
        >
          <WorkspaceLayoutIcon layout="cards" />
        </button>
      </div>
    );
    const CheckoutControls = cards ? CardCheckoutControls : React.Fragment;
    const CollectionWrapper = cards ? "div" : TableScroll;
    const Collection = cards ? "div" : "table";
    const CollectionBody = cards ? "div" : "tbody";
    const ItemRow = cards ? "article" : "tr";
    const DetailRow = cards ? "div" : "tr";
    const DetailCell = cards ? "div" : "td";
    const SortHeading = cards ? "div" : "th";
    const sortHeader = (key: SortKey, label: string) => {
      const index = activeSorts.findIndex((sort) => sort.key === key);
      const sort = activeSorts[index];
      return (
        <SortHeading
          aria-sort={
            cards
              ? undefined
              : sort
                ? index === 0
                  ? sort.descending
                    ? "descending"
                    : "ascending"
                  : "other"
                : "none"
          }
        >
          <button
            className="quiet small"
            title="Click to sort. Shift-click to add or change a secondary sort."
            aria-label={`Sort by ${label}${sort ? `, ${sort.descending ? "descending" : "ascending"}, order ${index + 1}` : ""}`}
            onClick={(event) =>
              setCheckoutSorts((current) =>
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
        </SortHeading>
      );
    };
    const columnHeaders = {
      priority: sortHeader("priority", "Priority"),
      checkout: sortHeader("checkout", "Checkout"),
      root: sortHeader("root", "Directory"),
      repository: sortHeader("repository", "Repository"),
      ticket: sortHeader("ticket", "Tickets"),
      status: sortHeader("status", "Workflow status"),
      recommended: <th>Recommended next step</th>,
      next: <th>{view === "work" ? "Checkout notes" : "Notes"}</th>,
      analysis: <th>PR assessment</th>,
      pr: <th>Pull request</th>,
      prStatus: <th title="Open, Draft, Merged, or Closed">PR status</th>,
      conflicts: (
        <th title="Merge conflict status from the PR health check">
          Merge conflicts
        </th>
      ),
      checks: (
        <th title="Check status from the PR health snapshot">Checks passed</th>
      ),
      approval: sortHeader("approvals", "Approvals"),
      reviewers: (
        <th title="Current GitHub approvers and approval dates">Approved by</th>
      ),
      git: sortHeader("branch", "Branch"),
      gitStatus: sortHeader("gitStatus", "Git status"),
      actions: <th className="checkout-actions-cell">Actions</th>,
    };
    const columnOrder: (keyof typeof columnHeaders)[] =
      view === "work"
        ? [
            "actions",
            "priority",
            "checkout",
            "next",
            "ticket",
            "status",
            "recommended",
            "repository",
            "git",
            "gitStatus",
            "pr",
            "prStatus",
            "conflicts",
            "checks",
            "analysis",
            "approval",
            "reviewers",
          ]
        : [
            "actions",
            "checkout",
            "root",
            "next",
            "ticket",
            "gitStatus",
            "status",
            "repository",
            "git",
            "pr",
          ];
    const cardLabels: Record<keyof typeof columnHeaders, string> = {
      checkout: "Checkout",
      root: "Directory",
      repository: "Repository",
      ticket: "Tickets",
      priority: "Priority",
      status: "Workflow status",
      recommended: "Recommended next step",
      next: view === "work" ? "Checkout notes" : "Notes",
      git: "Branch",
      gitStatus: "Git status",
      pr: "Pull request",
      prStatus: "PR status",
      conflicts: "Merge conflicts",
      checks: "Checks passed",
      analysis: "PR assessment",
      approval: "Approvals",
      reviewers: "Approved by",
      actions: "Actions",
    };
    return (
      <section className="panel checkout-panel">
        <CheckoutControls>
          {view !== "work" && (
            <div className="toolbar toolbar-start">
              <h2>
                <RowCount
                  shown={checkouts.length}
                  total={d.checkouts.length}
                  filtering={
                    !!(
                      nameFilter ||
                      ticketFilter ||
                      descriptionFilter ||
                      prFilter ||
                      branchFilter ||
                      repositoryFilter ||
                      reservationFilter ||
                      gitFilter ||
                      statusFilter.length > 0
                    )
                  }
                  noun="checkout"
                />
              </h2>
              <div className="filters">
                <FilterCountChip
                  id="clear-checkouts-filters"
                  count={
                    [
                      checkoutsNameFilter,
                      checkoutsTicketFilter,
                      checkoutsDescriptionFilter,
                      checkoutsPrFilter,
                      checkoutsBranchFilter,
                      repositoryFilter,
                      checkoutsReservationFilter,
                      checkoutsGitFilter,
                      statusFilter.length,
                    ].filter(Boolean).length
                  }
                  clearLabel="Clear filters"
                  onClear={() => {
                    setCheckoutsNameFilter("");
                    setCheckoutsTicketFilter("");
                    setCheckoutsDescriptionFilter("");
                    setCheckoutsPrFilter("");
                    setCheckoutsBranchFilter("");
                    setCheckoutsRepositoryFilter("");
                    setCheckoutsReservationFilter("");
                    setCheckoutsGitFilter("");
                    setCheckoutsStatusFilter("");
                  }}
                />
                <input
                  id="checkouts-name-filter"
                  type="search"
                  aria-label="Filter by checkout name"
                  placeholder="Filter by checkout name…"
                  value={checkoutsNameFilter}
                  onChange={(e) => setCheckoutsNameFilter(e.target.value)}
                />
                <input
                  id="checkouts-ticket-filter"
                  type="search"
                  aria-label="Filter by Linear ticket ID"
                  placeholder="Filter by ticket ID…"
                  value={checkoutsTicketFilter}
                  onChange={(e) => setCheckoutsTicketFilter(e.target.value)}
                />
                <input
                  id="checkouts-description-filter"
                  type="search"
                  aria-label="Filter by ticket title or description"
                  placeholder="Filter by ticket title or description…"
                  value={checkoutsDescriptionFilter}
                  onChange={(e) =>
                    setCheckoutsDescriptionFilter(e.target.value)
                  }
                />
                <input
                  id="checkouts-pr-filter"
                  type="search"
                  inputMode="numeric"
                  aria-label="Filter by PR number"
                  placeholder="Filter by PR #…"
                  value={checkoutsPrFilter}
                  onChange={(e) => setCheckoutsPrFilter(e.target.value)}
                />
                <input
                  id="checkouts-branch-filter"
                  type="search"
                  aria-label="Filter by branch"
                  placeholder="Filter by branch…"
                  value={checkoutsBranchFilter}
                  onChange={(e) => setCheckoutsBranchFilter(e.target.value)}
                />
                <select
                  id="checkouts-repository-filter"
                  aria-label="Filter by repository"
                  value={repositoryFilter}
                  onChange={(e) => setCheckoutsRepositoryFilter(e.target.value)}
                >
                  <option value="">All repositories</option>
                  {checkoutsRepositoryNames.map((name) => (
                    <option key={name} value={name}>
                      {name}
                    </option>
                  ))}
                </select>
                <select
                  id="checkouts-status-filter"
                  aria-label="Filter by workflow status"
                  value={statusFilter[0] || ""}
                  onChange={(e) => setCheckoutsStatusFilter(e.target.value)}
                >
                  <option value="">All workflow states</option>
                  {Object.entries(labels).map(([value, label]) => (
                    <option key={value} value={value}>
                      {label}
                    </option>
                  ))}
                </select>
                <WorkspaceChoiceFilter
                  idPrefix="checkouts"
                  field="reservation"
                  label="Reservation"
                  value={checkoutsReservationFilter}
                  onChange={setCheckoutsReservationFilter}
                  options={[
                    {
                      value: "reserved",
                      label: "Reserved",
                      title: "Show checkouts reserved for a ticket",
                    },
                    {
                      value: "unreserved",
                      label: "Unreserved",
                      title: "Show checkouts without a ticket",
                    },
                  ]}
                />
                <WorkspaceChoiceFilter
                  idPrefix="checkouts"
                  field="git"
                  label="Git status"
                  value={checkoutsGitFilter}
                  onChange={setCheckoutsGitFilter}
                  options={gitStatusFilterOptions}
                  multiple
                />
              </div>
            </div>
          )}
          {view === "checkouts" && (
            <JumpToFilters id="checkouts-jump-to-filters" />
          )}
          {view === "work" && <JumpToFilters id="workspace-jump-to-filters" />}
          {view === "work" && (
            <div
              className="workspace-filters"
              role="group"
              aria-label="Workspace filters"
            >
              <div className="workspace-filters-heading">
                <h2 id="workspace-row-count">
                  <RowCount
                    shown={checkouts.length}
                    total={d.checkouts.length}
                    filtering={activeFilterCount > 0}
                    noun="item"
                  />
                </h2>
                {activeFilterCount > 0 && (
                  <FilterCountChip
                    id="clear-workspace-filters"
                    count={activeFilterCount}
                    clearLabel="Clear filters"
                    onClear={() => {
                      setCheckoutNameFilter("");
                      setWorkspaceRepositoryFilter("");
                      setWorkspaceTicketFilter("");
                      setWorkspaceDescriptionFilter("");
                      setWorkspacePrFilter("");
                      setWorkspaceBranchFilter("");
                      setWorkspaceReservationFilter("");
                      setWorkspaceChecksFilter("");
                      setWorkspaceApprovalFilter("");
                      setWorkspaceAnalysisFilter("");
                      setWorkspaceGitFilter("");
                      setWorkspacePrStatusFilter("");
                      setWorkspaceConflictsFilter("");
                      setWorkspaceStatusFilter("");
                    }}
                  />
                )}
              </div>
              <div
                id="workspace-filter-fields"
                className="workspace-filter-fields"
              >
                <div className="workspace-filter-row">
                  <WorkspaceChoiceFilter
                    field="reservation"
                    label="Reservation"
                    value={workspaceReservationFilter}
                    onChange={setWorkspaceReservationFilter}
                    options={[
                      {
                        value: "reserved",
                        label: "Reserved",
                        title: "Show checkouts reserved for a ticket",
                      },
                      {
                        value: "unreserved",
                        label: "Unreserved",
                        title: "Show checkouts without a ticket",
                      },
                    ]}
                  />
                  <WorkspaceChoiceFilter
                    field="checks"
                    label="Checks passed"
                    value={workspaceChecksFilter}
                    onChange={setWorkspaceChecksFilter}
                    options={[
                      {
                        value: "yes",
                        label: "Yes",
                        title: "Show checkouts whose current PR checks passed",
                      },
                      {
                        value: "no",
                        label: "No",
                        title: "Show checkouts whose current PR checks failed",
                      },
                    ]}
                  />
                  <WorkspaceChoiceFilter
                    field="conflicts"
                    label="Merge conflicts"
                    value={workspaceConflictsFilter}
                    onChange={setWorkspaceConflictsFilter}
                    options={[
                      {
                        value: "yes",
                        label: "Yes",
                        title:
                          "Show checkouts whose current PR has merge conflicts",
                      },
                      {
                        value: "no",
                        label: "No",
                        title:
                          "Show checkouts whose current PR has no merge conflicts",
                      },
                    ]}
                  />
                  <WorkspaceChoiceFilter
                    field="approval"
                    label="Approvals"
                    value={workspaceApprovalFilter}
                    onChange={setWorkspaceApprovalFilter}
                    options={[
                      {
                        value: "none",
                        label: "None",
                        title:
                          "Show checkouts whose PR has no approvals and no required review",
                      },
                      {
                        value: "awaiting",
                        label: "Awaiting",
                        title:
                          "Show checkouts whose PR is awaiting a required approval",
                      },
                      {
                        value: "changes",
                        label: "Changes requested",
                        title: "Show checkouts whose PR has changes requested",
                      },
                      {
                        value: "approved",
                        label: "Approved",
                        title: "Show checkouts whose PR is approved",
                      },
                    ]}
                  />
                  <WorkspaceChoiceFilter
                    field="analysis"
                    label="PR assessment"
                    value={workspaceAnalysisFilter}
                    onChange={setWorkspaceAnalysisFilter}
                    options={[
                      {
                        value: "attention",
                        label: "Needs attention",
                        title:
                          "Show checkouts whose review analysis is flagged",
                      },
                      {
                        value: "clear",
                        label: "All accounted for",
                        title:
                          "Show checkouts whose review analysis found everything accounted for",
                      },
                    ]}
                  />
                  <WorkspaceChoiceFilter
                    field="git"
                    label="Git status"
                    value={workspaceGitFilter}
                    onChange={setWorkspaceGitFilter}
                    options={gitStatusFilterOptions}
                    multiple
                  />
                  <WorkspaceChoiceFilter
                    field="pr-status"
                    label="PR status"
                    value={workspacePrStatusFilter}
                    onChange={setWorkspacePrStatusFilter}
                    options={prStatusFilterOptions}
                  />
                </div>
                <div className="workspace-filter-row">
                  <WorkspaceStatusFilter
                    value={statusFilter}
                    onChange={(statuses) =>
                      setWorkspaceStatusFilter(statuses.join(","))
                    }
                  />
                  <WorkspaceSearchFilter
                    field="checkout"
                    label="Checkout name"
                    value={checkoutNameFilter}
                    onChange={setCheckoutNameFilter}
                  />
                  <WorkspaceSearchFilter
                    field="ticket"
                    label="Ticket ID"
                    value={workspaceTicketFilter}
                    onChange={setWorkspaceTicketFilter}
                  />
                  <WorkspaceSearchFilter
                    field="description"
                    label="Ticket title or description"
                    value={workspaceDescriptionFilter}
                    onChange={setWorkspaceDescriptionFilter}
                  />
                  <WorkspaceSearchFilter
                    field="pr"
                    label="PR number"
                    value={workspacePrFilter}
                    onChange={setWorkspacePrFilter}
                  />
                  <WorkspaceSearchFilter
                    field="branch"
                    label="Branch"
                    value={workspaceBranchFilter}
                    onChange={setWorkspaceBranchFilter}
                  />
                  <div className="workspace-filter-field">
                    <label
                      className="workspace-filter-label"
                      htmlFor="workspace-repository-filter"
                    >
                      Repository
                    </label>
                    <div className="workspace-filter-control">
                      <select
                        id="workspace-repository-filter"
                        value={repositoryFilter}
                        onChange={(event) =>
                          setWorkspaceRepositoryFilter(event.target.value)
                        }
                      >
                        <option value="" hidden>
                          &nbsp;
                        </option>
                        {workRepositoryNames.map((name) => (
                          <option key={name} value={name}>
                            {name}
                          </option>
                        ))}
                      </select>
                      <WorkspaceFilterClear
                        field="repository"
                        label="repository"
                        value={repositoryFilter}
                        onClear={() => setWorkspaceRepositoryFilter("")}
                      />
                    </div>
                  </div>
                </div>
              </div>
            </div>
          )}
          {(view === "work" || view === "checkouts") &&
            checkouts.length > 0 && (
              <CheckoutNavigation>
                {checkouts.map((checkout) => (
                  <a
                    key={checkout.id}
                    href={
                      view === "work"
                        ? routePath({ view: "work", checkoutId: checkout.id })
                        : checkoutRowPath(checkout.id)
                    }
                    onClick={(event) => {
                      if (
                        event.button !== 0 ||
                        event.metaKey ||
                        event.ctrlKey ||
                        event.shiftKey ||
                        event.altKey
                      )
                        return;
                      // Jumping within the page leaves the URL alone.
                      event.preventDefault();
                      scrollToWorkspaceCheckout(
                        `#${view === "work" ? "workspace" : "checkouts"}-checkout-${checkout.id}`,
                      );
                    }}
                  >
                    {checkoutName(checkout)}
                  </a>
                ))}
              </CheckoutNavigation>
            )}
          {cards && (
            <div
              className="checkout-sort-controls"
              aria-label="Workspace sorting"
            >
              {layoutToggle}
              <div className="actions">
                Sort by {columnHeaders.priority}
                {columnHeaders.checkout}
                {columnHeaders.repository}
                {columnHeaders.ticket}
              </div>
              <small>
                Shift-click a sort button to sort by multiple columns. Numbers
                show sort precedence.
              </small>
              {checkoutSorts.length > 0 && (
                <button
                  className="quiet small"
                  onClick={() => setCheckoutSorts([])}
                >
                  Reset sorting
                </button>
              )}
            </div>
          )}
        </CheckoutControls>
        {!d.checkouts.length ? (
          <div className="empty">
            <h3>No checkouts discovered</h3>
            <p>
              Add a directory in Settings → Directories to discover existing
              GitHub checkouts.
            </p>
            <button onClick={() => setView("checkouts")}>
              Manage checkouts
            </button>
          </div>
        ) : checkouts.length === 0 ? (
          <div className="empty" role="status">
            No checkouts match these filters.
          </div>
        ) : (
          <CollectionWrapper>
            <Collection
              id={
                cards
                  ? "workspace-cards"
                  : view === "work"
                    ? "development-table"
                    : "checkouts-table"
              }
              className={cards ? "workspace-cards" : undefined}
            >
              {!cards && (
                <thead>
                  {/* Sits in the sticky header so it stays reachable while scrolled. */}
                  {(view === "work" || checkoutSorts.length > 0) && (
                    <tr className="table-reset-sorting-row">
                      <th colSpan={columnOrder.length}>
                        {view === "work" && layoutToggle}
                        {checkoutSorts.length > 0 && (
                          <button
                            id={
                              view === "work"
                                ? "reset-workspace-sorting"
                                : "reset-checkouts-sorting"
                            }
                            type="button"
                            className="secondary small"
                            onClick={() => setCheckoutSorts([])}
                          >
                            Reset sorting
                          </button>
                        )}
                        <small>
                          Shift-click a column heading to sort by multiple
                          columns. Numbers show sort precedence.
                        </small>
                      </th>
                    </tr>
                  )}
                  <tr>
                    {columnOrder.map((column) => (
                      <React.Fragment key={column}>
                        {columnHeaders[column]}
                      </React.Fragment>
                    ))}
                  </tr>
                </thead>
              )}
              <CollectionBody>
                {checkouts.map((dir) => {
                  const root = checkoutRoot(dir);
                  const reservations = d.reservations.filter(
                    (r) => r.checkoutId === dir.id,
                  );
                  const active = reservations.find((r) => !r.releasedAt);
                  const item = d.items.find((i) => i.id === active?.workItemId);
                  const ticket = d.tickets.find((t) => t.id === item?.ticketId);
                  const pr = d.prs.find(
                    (pr) =>
                      pr.workItemId === item?.id && pr.head === dir.branch,
                  );
                  const prUrl = dir.prUrl || pr?.url;
                  const health = rowSubject(dir, item, prUrl);
                  // The work item's PR is the one shown only on its branch;
                  // otherwise the row shows, and checks, the checkout's PR.
                  const checkTarget =
                    item && item.branch === dir.branch
                      ? { workItemId: item.id }
                      : { checkoutId: dir.id };
                  const historicalItems = d.items.filter((i) =>
                    reservations.some((r) => r.workItemId === i.id),
                  );
                  const cells = {
                    priority: (
                      <td className="work-item-priority-cell">
                        {item ? (
                          <select
                            aria-label={`Priority for ${checkoutName(dir)}`}
                            value={item.priority}
                            disabled={busy}
                            onChange={(event) => {
                              const priority = Number(event.target.value);
                              void run(
                                () =>
                                  unwrap(
                                    rpc.setPriority({
                                      headers: headers(),
                                      input: { workItemId: item.id, priority },
                                    }),
                                  ),
                                "Priority updated",
                              );
                            }}
                          >
                            {priorities.map((priority) => (
                              <option
                                key={priority.value}
                                value={priority.value}
                              >
                                {priority.label}
                              </option>
                            ))}
                          </select>
                        ) : (
                          <span className="muted">—</span>
                        )}
                      </td>
                    ),
                    repository: (
                      <td className="checkout-repository-cell">
                        {(() => {
                          const name = repositoriesById.get(
                            dir.repositoryId || "",
                          )?.name;
                          return (
                            <span className="checkout-copy-value">
                              <span className="checkout-repository-value">
                                {name ? (
                                  <a
                                    className="external-link"
                                    href={githubRepositoryUrl(name)}
                                    target="_blank"
                                    rel="noreferrer"
                                    aria-label={`Open repository ${name} on GitHub`}
                                  >
                                    {name.split("/").map((part, i) => (
                                      <React.Fragment key={i}>
                                        {i > 0 && (
                                          <>
                                            /<wbr />
                                          </>
                                        )}
                                        {part}
                                      </React.Fragment>
                                    ))}
                                    {"\u00a0"}
                                    <span aria-hidden="true">↗</span>
                                  </a>
                                ) : (
                                  "—"
                                )}
                              </span>
                              {name && (
                                <CopyIconButton
                                  text={name}
                                  label={`Copy repository ${name}`}
                                  tooltip="Copy repository"
                                />
                              )}
                            </span>
                          );
                        })()}
                      </td>
                    ),
                    root: (
                      <td className="checkout-root-cell">
                        <span className="checkout-copy-value">
                          <code className="checkout-root-value">
                            {root
                              ? root.split("/").map((part, i) => (
                                  <React.Fragment key={i}>
                                    {i > 0 && (
                                      <>
                                        /<wbr />
                                      </>
                                    )}
                                    {part}
                                  </React.Fragment>
                                ))
                              : "—"}
                          </code>
                          {root && (
                            <CopyIconButton
                              text={root}
                              label={`Copy root ${root}`}
                              tooltip="Copy root path"
                            />
                          )}
                        </span>
                      </td>
                    ),
                    checkout: (
                      <td className="checkout-identity-cell">
                        <CheckoutPath
                          path={dir.path}
                          title={dir.title}
                          nameClassName="checkout-parent-name"
                          link={
                            view === "checkouts"
                              ? {
                                  href: routePath({
                                    view: "work",
                                    checkoutId: dir.id,
                                  }),
                                  label: `View ${checkoutName(dir)} in Workspace`,
                                  hint: WORKSPACE_ROW_HINT,
                                  onClick: (event) => followLink(event),
                                }
                              : {
                                  href: checkoutRowPath(dir.id),
                                  label: `View ${checkoutName(dir)} in Checkouts`,
                                  hint: CHECKOUTS_ROW_HINT,
                                  onClick: (event) => followLink(event),
                                }
                          }
                        />
                        {/* Renaming lives in the Checkouts table only. */}
                        {view === "checkouts" && (
                          <button
                            className="secondary small"
                            onClick={() =>
                              setDialog({
                                title: "Rename checkout",
                                description: dir.path,
                                fields: [
                                  {
                                    name: "title",
                                    label: "Display title",
                                    value:
                                      dir.title ||
                                      dir.path
                                        .split("/")
                                        .filter(Boolean)
                                        .at(-1),
                                  },
                                ],
                                submit: "Save title",
                                onSubmit: (values) =>
                                  unwrap(
                                    rpc.renameCheckout({
                                      headers: headers(),
                                      input: {
                                        checkoutId: dir.id,
                                        title: values.title,
                                      },
                                    }),
                                  ),
                              })
                            }
                          >
                            Rename
                          </button>
                        )}
                        {view === "checkouts" && (
                          <button
                            id={`remove-checkout-${dir.id}`}
                            className="secondary small"
                            type="button"
                            aria-busy={busy}
                            disabled={busy || !!active}
                            title={
                              active
                                ? "Unreserve this checkout before removing it"
                                : "Hide this checkout; history is retained"
                            }
                            aria-label={`Remove ${checkoutName(dir)}`}
                            onClick={() =>
                              void run(
                                () =>
                                  unwrap(
                                    rpc.removeCheckout({
                                      headers: headers(),
                                      input: { checkoutId: dir.id },
                                    }),
                                  ),
                                "Checkout removed",
                              )
                            }
                          >
                            Remove
                          </button>
                        )}
                        {dir.error && (
                          <small className="error">{dir.error}</small>
                        )}
                      </td>
                    ),
                    ticket: (
                      <td className="reserved-ticket-cell">
                        {item ? (
                          <div className="stack-tight">
                            {workItemTickets(item, "checkout")}
                            <button
                              id={`unreserve-checkout-${dir.id}`}
                              type="button"
                              className="secondary small"
                              disabled={busy}
                              title="Release this checkout from its ticket"
                              onClick={() => unreserveCheckout(item)}
                            >
                              Unreserve
                            </button>
                            <button
                              id={`change-primary-ticket-${dir.id}`}
                              type="button"
                              className="secondary small"
                              disabled={busy}
                              title="Choose a different primary ticket for this work item"
                              onClick={() =>
                                setPrimaryTicketItem({
                                  item,
                                  branch: dir.branch,
                                })
                              }
                            >
                              Change ticket
                            </button>
                          </div>
                        ) : (
                          <div className="stack-tight">
                            {!active && dir.available && dir.repositoryId && (
                              <button
                                id={`reserve-checkout-${dir.id}`}
                                type="button"
                                className="secondary small"
                                title="Reserve this checkout for a ticket"
                                onClick={() => setReserveCheckout(dir)}
                              >
                                Reserve
                              </button>
                            )}
                          </div>
                        )}
                      </td>
                    ),
                    status: (
                      <td className="workflow-status-cell">
                        {item && ticket ? (
                          <>
                            <Badge
                              className="workflow-status-chip"
                              data-status={item.status}
                            >
                              {labels[item.status]}
                            </Badge>
                            <select
                              aria-label={`Change workflow status for ${dir.path}`}
                              value=""
                              disabled={busy}
                              onChange={(event) =>
                                changeStatus(item, event.target.value)
                              }
                            >
                              <option value="">Change status…</option>
                              {Object.keys(labels).map((target: string) => (
                                <option key={target} value={target}>
                                  {labels[target]}
                                </option>
                              ))}
                            </select>
                          </>
                        ) : (
                          <span className="muted">No active work item</span>
                        )}
                      </td>
                    ),
                    recommended: (
                      <td className="recommended-step-cell">
                        {item && d.recommendations[item.id] ? (
                          <div id={`recommended-step-${dir.id}`}>
                            {d.recommendations[item.id].text}
                            <small>{d.recommendations[item.id].owner}</small>
                          </div>
                        ) : (
                          <span className="muted">—</span>
                        )}
                      </td>
                    ),
                    next: (
                      <td>
                        <CheckoutCommentCell
                          id={`checkouts-comment-${dir.id}`}
                          checkoutId={dir.id}
                          comment={dir.comment}
                          wrap={view === "work"}
                        />
                      </td>
                    ),
                    analysis: (
                      <td className="review-check-cell">
                        {prUrl ? (
                          <>
                            <ReviewAnalysis
                              key={`analysis-${health.id}`}
                              item={health}
                              context={{
                                checkout: dir,
                                ticket,
                                prUrl: dir.prUrl || pr?.url,
                              }}
                              prUrl={dir.prUrl || pr?.url}
                              reviewDecision={
                                !dir.prError && dir.prApprovalSyncedAt
                                  ? dir.prReviewDecision
                                  : null
                              }
                              headSha={
                                pr?.url === (dir.prUrl || pr?.url)
                                  ? pr?.headSha
                                  : null
                              }
                            />
                            <ReviewCheckCell
                              key={health.id}
                              item={health}
                              target={checkTarget}
                              context={{
                                checkout: dir,
                                ticket,
                                prUrl: dir.prUrl || pr?.url,
                              }}
                              reviewDecision={
                                !dir.prError && dir.prApprovalSyncedAt
                                  ? dir.prReviewDecision
                                  : null
                              }
                            />
                          </>
                        ) : (
                          <span className="muted">No PR</span>
                        )}
                      </td>
                    ),
                    pr: (
                      <td className="review-check-cell">
                        <div className="stack-tight">
                          {dir.prUrl ? (
                            <PullRequestLink href={dir.prUrl} icon>
                              #{dir.prNumber}
                            </PullRequestLink>
                          ) : pr ? (
                            <PullRequestLink href={pr.url} icon>
                              #{pr.number}
                            </PullRequestLink>
                          ) : (
                            <span className="muted">
                              {dir.prError || "No PR found"}
                            </span>
                          )}
                          {dir.repositoryId && dir.branch ? (
                            <button
                              type="button"
                              id={`choose-pr-${dir.id}`}
                              className="secondary small"
                              disabled={busy}
                              onClick={() =>
                                // On its work item's branch, a checkout shows
                                // the work item's PR, so choose it there.
                                item?.branch === dir.branch
                                  ? choosePullRequest(
                                      { workItemId: item.id },
                                      `Choose PR · ${ticket?.identifier ?? dir.branch}`,
                                      pr?.number,
                                    )
                                  : choosePullRequest(
                                      { checkoutId: dir.id },
                                      `Choose PR · ${dir.branch}`,
                                      dir.prNumber,
                                    )
                              }
                            >
                              {dir.prUrl || pr ? "Change PR" : "Choose PR"}
                            </button>
                          ) : null}
                        </div>
                      </td>
                    ),
                    prStatus: (
                      <td>
                        {dir.prUrl || pr?.url ? (
                          <PRStatus
                            state={
                              dir.prUrl
                                ? !dir.prError
                                  ? dir.prState
                                  : null
                                : !pr?.error
                                  ? pr?.state
                                  : null
                            }
                            draft={dir.prUrl ? dir.prDraft : pr?.draft}
                          />
                        ) : (
                          <span className="muted">No PR</span>
                        )}
                      </td>
                    ),
                    conflicts: (
                      <td>
                        <MergeConflicts
                          item={health}
                          prUrl={dir.prUrl || pr?.url}
                          prState={
                            dir.prUrl
                              ? !dir.prError
                                ? dir.prState
                                : null
                              : !pr?.error
                                ? pr?.state
                                : null
                          }
                          headSha={
                            pr?.url === (dir.prUrl || pr?.url)
                              ? pr?.headSha
                              : null
                          }
                        />
                      </td>
                    ),
                    checks: (
                      <td>
                        <ChecksPassed
                          item={health}
                          prUrl={dir.prUrl || pr?.url}
                          headSha={
                            pr?.url === (dir.prUrl || pr?.url)
                              ? pr?.headSha
                              : null
                          }
                        />
                      </td>
                    ),
                    approval: (
                      <td className="pr-approval-cell">
                        <PRApproval checkout={dir} reviewCheck={health} />
                      </td>
                    ),
                    reviewers: (
                      <td className="reviewed-by-cell">
                        <ApprovedBy checkout={dir} />
                      </td>
                    ),
                    git: (
                      <td title={`Git state checked: ${date(dir.observedAt)}`}>
                        {dir.repositoryId ? (
                          <IconLabeled kind="branch">
                            <BranchName
                              branch={dir.branch}
                              repositoryId={dir.repositoryId}
                              checkoutId={dir.id}
                            />
                          </IconLabeled>
                        ) : (
                          <span className="muted">No Git repository</span>
                        )}
                      </td>
                    ),
                    gitStatus: (
                      <td>
                        <GitStatus checkout={dir} />
                      </td>
                    ),
                    actions: (
                      <td className="checkout-actions-cell">
                        <div className="stack-tight checkout-actions">
                          {!dir.repositoryId && (
                            <button
                              id={`clone-repository-${dir.id}`}
                              type="button"
                              className="secondary small"
                              disabled={!dir.available}
                              onClick={() => setCloneTarget(dir)}
                            >
                              Checkout
                            </button>
                          )}
                          {historyButton(
                            `checkout-${dir.id}`,
                            historicalItems.map((i) => i.id),
                            checkoutName(dir),
                          )}
                          <AgentActions
                            checkout={dir}
                            ticket={ticket}
                            workItemId={item?.id}
                            repository={
                              d.repositories.find(
                                (r) => r.id === dir.repositoryId,
                              )?.name || ""
                            }
                            disabled={
                              !dir.available || item?.preparation === "running"
                            }
                            // Workspace shows Reserve in the Ticket column.
                            onReserve={
                              view !== "work" &&
                              !active &&
                              dir.available &&
                              dir.repositoryId
                                ? () => setReserveCheckout(dir)
                                : undefined
                            }
                            onUnreserve={
                              item ? () => unreserveCheckout(item) : undefined
                            }
                          />
                        </div>
                      </td>
                    ),
                  };
                  return (
                    <React.Fragment key={dir.id}>
                      <ItemRow
                        id={`${view === "work" ? "workspace" : "checkouts"}-checkout-${dir.id}`}
                        tabIndex={-1}
                        className={
                          cards
                            ? "workspace-card workspace-checkout-entry"
                            : "workspace-checkout-entry"
                        }
                        aria-label={cards ? checkoutName(dir) : undefined}
                      >
                        {(cards
                          ? ([
                              ...(
                                ["checkout", "root", "ticket"] as const
                              ).filter((column) =>
                                columnOrder.includes(column),
                              ),
                              ...columnOrder.filter(
                                (column) =>
                                  column !== "checkout" &&
                                  column !== "root" &&
                                  column !== "ticket",
                              ),
                            ] as typeof columnOrder)
                          : columnOrder
                        ).map((column) => {
                          const content = (
                            <>
                              {view === "work" &&
                                !active &&
                                column !== "priority" &&
                                column !== "checkout" &&
                                column !== "next" &&
                                column !== "root" &&
                                column !== "repository" &&
                                column !== "ticket" && (
                                  <div className="unreserved-ticket-notice">
                                    <Badge tone="red">No ticket</Badge>
                                  </div>
                                )}
                              {cells[column].props.children}
                            </>
                          );

                          return cards ? (
                            <section
                              key={column}
                              className={`workspace-card-field workspace-card-${column}`}
                            >
                              {column !== "checkout" && (
                                <h3>{cardLabels[column]}</h3>
                              )}
                              <div
                                className={`workspace-card-value ${cells[column].props.className || ""}`}
                                title={cells[column].props.title}
                              >
                                {content}
                              </div>
                            </section>
                          ) : (
                            <React.Fragment key={column}>
                              {React.cloneElement(cells[column], {}, content)}
                            </React.Fragment>
                          );
                        })}
                      </ItemRow>
                      {historyOpen(`checkout-${dir.id}`) && (
                        <DetailRow
                          className={
                            cards ? "workspace-card-history" : undefined
                          }
                        >
                          <DetailCell
                            className="checkout-detail-cell"
                            colSpan={cards ? undefined : columnOrder.length}
                          >
                            {workItemHistory(
                              historicalItems.map((i) => i.id),
                              "Work items associated with this checkout",
                              "History is retained after reservations are removed. Each work item’s history follows it across checkouts.",
                            )}
                          </DetailCell>
                        </DetailRow>
                      )}
                    </React.Fragment>
                  );
                })}
              </CollectionBody>
            </Collection>
          </CollectionWrapper>
        )}
      </section>
    );
  }
  // `primaryExtra` renders beside the primary ticket's ID.
  function workItemTickets(item: WorkItem, location = "card") {
    if (!d) return null;
    const primary = d.tickets.find((t) => t.id === item.ticketId);
    const tickets = primary
      ? [primary, ...item.additionalTickets]
      : item.additionalTickets;
    return (
      <div
        className="work-item-tickets stack-tight"
        id={`work-item-tickets-${location}-${item.id}`}
      >
        {tickets.map((ticket) => (
          <div className="work-item-ticket" key={ticket.id}>
            <div className="stack-tight">
              <div className="actions">
                <TicketLink ticket={ticket} icon={location === "checkout"} />
                {ticket.id === item.ticketId && <Badge>Primary</Badge>}
              </div>
              <button
                className="ticket-link"
                aria-label={`View the description of ${ticket.identifier}`}
                onClick={() => setDescriptionTicketId(ticket.id)}
              >
                {ticket.title}
              </button>
            </div>
            {ticket.id !== item.ticketId && (
              <button
                className="secondary small"
                aria-busy={busy}
                disabled={busy}
                aria-label={`Remove ${ticket.identifier} from work item`}
                onClick={() =>
                  void run(
                    () =>
                      unwrap(
                        rpc.removeWorkItemTicket({
                          headers: headers(),
                          input: { workItemId: item.id, ticketId: ticket.id },
                        }),
                      ),
                    "Ticket removed from work item",
                  )
                }
              >
                Remove
              </button>
            )}
          </div>
        ))}
        <button
          className="quiet small"
          id={`add-work-item-ticket-${location}-${item.id}`}
          aria-busy={busy}
          disabled={busy}
          onClick={() => setAddTicketsItem(item)}
        >
          + Add ticket
        </button>
      </div>
    );
  }
  function unreserveCheckout(item: WorkItem) {
    const ticket = d?.tickets.find((ticket) => ticket.id === item.ticketId);
    const reservation = d?.reservations.find(
      (reservation) =>
        reservation.workItemId === item.id && !reservation.releasedAt,
    );
    const checkout = d?.checkouts.find(
      (checkout) => checkout.id === reservation?.checkoutId,
    );
    const sessionsField = {
      name: "sessions",
      label: "Active sessions",
      type: "radio",
      options: [
        { value: "stop", label: "Close active sessions" },
        { value: "keep", label: "Leave active sessions running" },
      ],
    };
    const confirm = (hasSessions: boolean) =>
      setDialog({
        title: "Unreserve checkout",
        description: `${ticket ? `${ticket.identifier} · ${ticket.title}\n` : ""}${checkout?.path || ""}`,
        warning: hasSessions
          ? "The checkout contains active sessions."
          : undefined,
        fields: hasSessions ? [sessionsField] : undefined,
        submit: "Unreserve",
        onSubmit: async (values) => {
          const result = await unwrap(
            rpc.releaseCheckout({
              headers: headers(),
              input: {
                workItemId: item.id,
                confirmOpenSessions: values.sessions === "keep",
                stopOpenSessions: values.sessions === "stop",
              },
            }),
          );
          // Sessions started since the dialog opened still need a choice.
          if (result.requires_session_confirmation) {
            confirm(true);
            return false;
          }
          return result;
        },
      });
    const sessions = sessionSnapshot.data;
    confirm(
      !!checkout &&
        !!sessions &&
        (sessions.occupied_checkouts.includes(checkout.id) ||
          sessions.runs.some(
            (run) => run.checkout_id === checkout.id && !run.closed,
          ) ||
          sessions.terminals.some(
            (terminal) =>
              terminal.checkout_id === checkout.id && !terminal.closed,
          )),
    );
  }
  // Shows or hides a row's work item history: one row's at a time.
  // `subject` names the row, unique within the view.
  function historyButton(subject: string, itemIds: string[], label: string) {
    if (!itemIds.length) return null;
    const open = historyOpen(subject);
    return (
      <button
        id={`history-${subject}`}
        type="button"
        className="secondary small"
        aria-expanded={open}
        aria-label={`${open ? "Hide" : "Show"} work item history for ${label}`}
        onClick={() => setHistory(open ? null : { view, subject, itemIds })}
      >
        {open ? "Hide history" : "History"}
      </button>
    );
  }
  function historyOpen(subject: string) {
    return history?.view === view && history.subject === subject;
  }
  // The work items for a row, each with its reservations, review rounds and
  // activity. Shared by every table with a History button.
  function workItemHistory(itemIds: string[], heading: string, note: string) {
    if (!d) return null;
    return (
      <div className="checkout-detail">
        <h3>{heading}</h3>
        <p className="muted">{note}</p>
        {d.items
          .filter((item) => itemIds.includes(item.id))
          .map((item) => {
            const ticket = d.tickets.find((t) => t.id === item.ticketId);
            if (!ticket) return null;
            return (
              <section key={item.id}>
                <h4>
                  {ticket.identifier} · {ticket.title}
                </h4>
                {d.reservations
                  .filter((r) => r.workItemId === item.id)
                  .map((r) => {
                    const dir = d.checkouts.find(
                      (dir) => dir.id === r.checkoutId,
                    );
                    const dirName =
                      dir?.title || dir?.path.split("/").filter(Boolean).at(-1);
                    return (
                      <div key={r.id}>
                        <p className="muted">
                          Reserved{dirName ? ` in ${dirName}` : ""}{" "}
                          {date(r.insertedAt)} ·{" "}
                          {r.releasedAt
                            ? `Unreserved ${date(r.releasedAt)}`
                            : "Active reservation"}
                        </p>
                      </div>
                    );
                  })}
                {itemActions(item, ticket, true)}
              </section>
            );
          })}
      </div>
    );
  }
  // The work items a PR belongs to: those with that PR, and those reserved in
  // its checkout on its branch.
  function pullRequestItemIds(
    dir: Dashboard["checkouts"][number],
    url: string,
  ) {
    if (!d) return [];
    return d.items
      .filter(
        (item) =>
          d.prs.some((pr) => pr.url === url && pr.workItemId === item.id) ||
          (item.branch === dir.branch &&
            d.reservations.some(
              (r) => r.checkoutId === dir.id && r.workItemId === item.id,
            )),
      )
      .map((item) => item.id);
  }
  function ticketItemIds(ticket: Ticket) {
    return (d?.items || [])
      .filter(
        (item) =>
          item.ticketId === ticket.id ||
          item.additionalTickets.some((t) => t.id === ticket.id),
      )
      .map((item) => item.id);
  }
  function itemActions(item: WorkItem, _ticket: Ticket, showHistory = false) {
    if (!d) return null;
    const ticket = d.tickets.find((t) => t.id === item.ticketId);
    if (!ticket) return null;
    const repo = d.repositories.find((r) => r.id === item.repositoryId);
    const reservation = d.reservations.find(
      (r) => r.workItemId === item.id && !r.releasedAt,
    );
    const checkout = d.checkouts.find(
      (dir) => dir.id === reservation?.checkoutId,
    );
    const pr = d.prs.find((p) => p.workItemId === item.id);
    const rec = d.recommendations[item.id];
    const cycles = d.cycles
      .filter((c) => c.workItemId === item.id)
      .sort((a, b) => b.sequence - a.sequence);
    return (
      <article key={item.id} className="work-card">
        <div className="section-heading">
          <div>
            <span className="eyebrow">REPOSITORY</span>
            <h3>{repo?.name}</h3>
          </div>
          <Badge tone={item.status === "merged" ? "green" : "blue"}>
            {labels[item.status]}
          </Badge>
        </div>
        {workItemTickets(item)}
        <div className="recommendation">
          <span className="recommendation-icon">↗</span>
          <div>
            <strong>{rec?.text}</strong>
            <small>
              Action owner: {rec?.owner || item.owner} · Recommendation only
            </small>
          </div>
        </div>
        <dl className="facts">
          <div>
            <dt>Reserved checkout</dt>
            <dd>
              {checkout ? (
                <>
                  <code>{checkout.path}</code>
                  <Copy text={checkout.path} />
                </>
              ) : (
                "Not reserved"
              )}
            </dd>
          </div>
          <div>
            <dt>Prepared branch</dt>
            <dd>
              {item.branch ? (
                <>
                  <code>{item.branch}</code>
                  <Copy text={item.branch} />
                </>
              ) : (
                "Not prepared"
              )}
            </dd>
          </div>
          <div>
            <dt>Testing</dt>
            <dd>{item.testing.replaceAll("_", " ")}</dd>
          </div>
          <div>
            <dt>GitHub observation</dt>
            <dd>
              {pr ? (
                <>
                  <PullRequestLink href={pr.url} icon>
                    #{pr.number}
                  </PullRequestLink>{" "}
                  · {pr.state}
                  <small>{date(pr.syncedAt)}</small>
                </>
              ) : (
                "No PR linked"
              )}
            </dd>
          </div>
        </dl>
        {(item.preparationError || pr?.error || checkout?.error) && (
          <p className="error">
            {item.preparationError || pr?.error || checkout?.error}
          </p>
        )}
        {item.preparation === "running" && (
          <p className="muted">
            Branch preparation is running or was interrupted. Inspect the
            checkout before retrying.{" "}
            <button
              className="quiet"
              onClick={() =>
                setDialog({
                  title: "Reconcile interrupted preparation",
                  description:
                    "Inspect the current branch and record the outcome. This does not change Git files or unreserve the checkout.",
                  submit: "Inspect and reconcile",
                  onSubmit: () =>
                    unwrap(
                      rpc.reconcileBranch({
                        headers: headers(),
                        input: { workItemId: item.id },
                      }),
                    ),
                })
              }
            >
              Reconcile
            </button>
          </p>
        )}
        <div className="actions">
          {reservation && checkout && (
            <AgentActions
              checkout={checkout}
              ticket={ticket}
              workItemId={item.id}
              repository={repo?.name || ""}
              disabled={!checkout.available || item.preparation === "running"}
              onUnreserve={() => unreserveCheckout(item)}
            />
          )}
          <button
            className="quiet"
            onClick={() =>
              setDialog({
                title: "Assign action owner",
                fields: [{ name: "owner", label: "Owner", value: item.owner }],
                submit: "Save owner",
                onSubmit: (v) =>
                  unwrap(
                    rpc.setOwner({
                      headers: headers(),
                      input: { workItemId: item.id, owner: v.owner },
                    }),
                  ),
              })
            }
          >
            Assign owner
          </button>
          {!reservation ? (
            <button
              className="secondary"
              onClick={() =>
                setDialog({
                  title: `Reserve checkout · ${ticket.identifier}`,
                  description: ticket.title,
                  fields: [
                    {
                      name: "checkout",
                      label: repo?.name || "Checkout",
                      options: d.checkouts
                        .filter((x) => x.repositoryId === item.repositoryId)
                        .map((x) => ({
                          value: x.id,
                          label: `${x.path} · ${x.branch || "detached HEAD"}${x.dirty ? " · changes present" : ""}`,
                          disabled:
                            !x.available ||
                            d.reservations.some(
                              (r) => r.checkoutId === x.id && !r.releasedAt,
                            ),
                        })),
                    },
                  ],
                  submit: "Reserve without Git changes",
                  onSubmit: async (v) => {
                    await unwrap(
                      rpc.reserveCheckout({
                        headers: headers(),
                        input: {
                          workItemId: item.id,
                          checkoutId: v.checkout,
                        },
                      }),
                    );
                    clearUnreservedFilter();
                  },
                })
              }
            >
              Reserve checkout
            </button>
          ) : (
            <>
              <button
                className="secondary"
                onClick={() => unreserveCheckout(item)}
              >
                Unreserve
              </button>
              <button
                className="secondary"
                aria-busy={item.preparation === "running"}
                disabled={
                  item.preparation === "running" ||
                  item.preparation === "succeeded"
                }
                onClick={() =>
                  setDialog({
                    title: "Prepare ticket branch",
                    description: `Fetch origin/main, fast-forward local main, then create and check out ${ticket.identifier} in ${checkout?.path}. Existing branches and unsafe working trees are refused.`,
                    submit: "Prepare branch",
                    onSubmit: () =>
                      unwrap(
                        rpc.prepareBranch({
                          headers: headers(),
                          input: { workItemId: item.id },
                        }),
                      ),
                  })
                }
              >
                Prepare branch
              </button>
              <button
                className="secondary"
                aria-busy={busy}
                disabled={busy}
                onClick={() =>
                  run(async () => {
                    const result = await unwrap(
                      rpc.developmentHelper({
                        headers: headers(),
                        input: { workItemId: item.id },
                      }),
                    );
                    setDialog({
                      title: `Start development · ${ticket.identifier}`,
                      description: ticket.title,
                      text: result.text,
                    });
                  }, "Instructions ready; status unchanged")
                }
              >
                Start development
              </button>
            </>
          )}
          <button
            className="quiet"
            onClick={() =>
              choosePullRequest(
                { workItemId: item.id },
                `Choose PR · ${ticket.identifier}`,
                d.prs.find((pr) => pr.workItemId === item.id)?.number,
              )
            }
          >
            Choose PR
          </button>
          <GithubIdentitySelect
            id={`work-item-identity-${item.id}`}
            label="GitHub identity"
            target={{ workItemId: item.id }}
            value={item.githubLogin}
            fallback={`Repository default${repo?.githubLogin ? ` (${repo.githubLogin})` : ""}`}
          />
        </div>
        <div className="manual-actions">
          <span className="eyebrow">MANUAL WORKFLOW ACTIONS</span>
          <div className="actions">
            <label>
              Workflow status
              <select
                aria-label={`Change workflow status for ${ticket.identifier}`}
                value={item.status}
                disabled={busy}
                onChange={(event) => changeStatus(item, event.target.value)}
              >
                {Object.entries(labels).map(([value, label]) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </select>
            </label>
            {(item.status === "ready_for_review" ||
              (item.status === "awaiting_reviews" &&
                (!cycles[0] ||
                  cycles[0].completedAt ||
                  cycles[0].expectedReviewers.length === 0))) && (
              <button
                onClick={() =>
                  setDialog({
                    title: "Register reviews requested",
                    description:
                      item.status === "awaiting_reviews"
                        ? "Optionally track individual reviewers in the current round. Enter GitHub logins or names, separated by commas. This does not send requests."
                        : "Send requests externally first. Enter GitHub logins or names, separated by commas. This starts a tracked review round.",
                    fields: [
                      { name: "reviewers", label: "Expected reviewers" },
                    ],
                    submit: "Track reviewers",
                    onSubmit: (v) =>
                      unwrap(
                        rpc.requestReviews({
                          headers: headers(),
                          input: {
                            workItemId: item.id,
                            reviewers: v.reviewers
                              .split(",")
                              .map((s) => s.trim())
                              .filter(Boolean),
                          },
                        }),
                      ),
                  })
                }
              >
                Track expected reviewers
              </button>
            )}
          </div>
        </div>
        {cycles.length > 0 && (
          <details>
            <summary>
              Review history · {cycles.length} round
              {cycles.length === 1 ? "" : "s"}
            </summary>
            {cycles.map((c) => (
              <div className="review-round" key={c.id}>
                <strong>Round {c.sequence}</strong>
                <span className="muted">{date(c.insertedAt)}</span>
                <p>{c.expectedReviewers.join(", ")}</p>
                <pre>{JSON.stringify(c.manualReviews, null, 2)}</pre>
                <button
                  className="quiet small"
                  onClick={() =>
                    setDialog({
                      title: `Record review · round ${c.sequence}`,
                      fields: [
                        {
                          name: "reviewer",
                          label: "Reviewer",
                          options: c.expectedReviewers.map((r) => ({
                            value: r,
                            label: r,
                          })),
                        },
                        {
                          name: "decision",
                          label: "Review outcome",
                          options: [
                            { value: "APPROVED", label: "Approved" },
                            {
                              value: "CHANGES_REQUESTED",
                              label: "Changes requested",
                            },
                            { value: "COMMENTED", label: "Comments only" },
                          ],
                        },
                        {
                          name: "rationale",
                          label: "Evidence / reference",
                          type: "textarea",
                        },
                      ],
                      submit: "Record evidence (status unchanged)",
                      onSubmit: (v) =>
                        unwrap(
                          rpc.recordReview({
                            headers: headers(),
                            input: {
                              cycleId: c.id,
                              reviewer: v.reviewer,
                              decision: v.decision,
                              rationale: v.rationale,
                            },
                          }),
                        ),
                    })
                  }
                >
                  Record manual review
                </button>
              </div>
            ))}
          </details>
        )}
        <details open={showHistory || undefined}>
          <summary>Activity & audit history</summary>
          {!d.events.some((event) => event.workItemId === item.id) && (
            <p className="muted">No recorded activity yet.</p>
          )}
          <ol className="timeline">
            {d.events
              .filter((e) => e.workItemId === item.id)
              .map((e) => (
                <li key={e.id}>
                  <strong>
                    {e.kind === "checkout_released"
                      ? "Checkout unreserved"
                      : e.kind.replaceAll("_", " ")}
                  </strong>
                  <small>
                    {date(e.insertedAt)} · {e.source} · {e.actor}
                  </small>
                  {e.previousStatus !== e.newStatus && (
                    <p>
                      {historyStatusLabel(e.previousStatus)} →{" "}
                      {historyStatusLabel(e.newStatus)}
                    </p>
                  )}
                  {e.rationale && <p>{e.rationale}</p>}
                  {Object.keys(e.evidence).length > 0 && (
                    <details>
                      <summary>Evidence</summary>
                      <pre>{JSON.stringify(e.evidence, null, 2)}</pre>
                    </details>
                  )}
                </li>
              ))}
          </ol>
        </details>
      </article>
    );
  }
  return React.createElement(
    TerminalHistoryProvider,
    { dashboard: d },
    <div
      className="app-shell"
      // Pull Requests and Workspace have no tab bar, so their panels keep the
      // page's top margin under the app header while they scroll.
      style={
        {
          "--panel-gap":
            view === "work" || view === "pullRequests" ? "24px" : "0px",
        } as React.CSSProperties
      }
    >
      <aside className="sidebar">
        <div className="brand">
          <a
            id="nav-user-guide"
            className={["brand-link", brandIntro && "brand-link-intro"]
              .filter(Boolean)
              .join(" ")}
            onAnimationEnd={() => setBrandIntro(false)}
            href={routePath({ view: "guide" })}
            title="User guide"
            aria-current={view === "guide" && !sessionOpen ? "page" : undefined}
            onClick={(event) => {
              if (modifiedClick(event)) return;
              event.preventDefault();
              closeSessionPanels();
              setView("guide");
            }}
          >
            {appName}
          </a>
          <BrandMark />
        </div>
        <nav aria-label="Main navigation">
          {(
            [
              ["documents", "✎", VIEW_TITLES.documents],
              [
                "plans",
                <span className="hero-queue-list size-4" />,
                VIEW_TITLES.plans,
              ],
              [
                "checkouts",
                <LinkIcon kind="checkout" />,
                VIEW_TITLES.checkouts,
              ],
              [
                "pullRequests",
                <LinkIcon kind="pr" />,
                VIEW_TITLES.pullRequests,
              ],
              ["tickets", <LinkIcon kind="ticket" />, VIEW_TITLES.tickets],
              [
                "work",
                <span className="hero-rocket-launch size-4" />,
                VIEW_TITLES.work,
              ],
              ["tmux", null, VIEW_TITLES.tmux],
            ] as const
          ).map(([key, icon, title]) => (
            <React.Fragment key={key}>
              {key === "tmux" ? (
                <div className="sidebar-nav-sessions">
                  <a
                    id="nav-tmux"
                    className="nav-link"
                    href={viewPath(key)}
                    title={SESSIONS_NAV_HINT}
                    aria-current={
                      view === key && !sessionOpen ? "page" : undefined
                    }
                    onClick={(event) => {
                      if (modifiedClick(event)) return;
                      event.preventDefault();
                      closeSessionPanels();
                      setView(key);
                    }}
                  >
                    <span aria-hidden />
                    {title}
                  </a>
                  <TerminalHistoryMenu id="nav-session-history" />
                </div>
              ) : (
                <a
                  id={`nav-${key}`}
                  className="nav-link"
                  href={viewPath(key)}
                  aria-current={
                    view === key && !sessionOpen ? "page" : undefined
                  }
                  onClick={(event) => {
                    if (modifiedClick(event)) return;
                    event.preventDefault();
                    closeSessionPanels();
                    setView(key);
                  }}
                >
                  <span aria-hidden>{icon}</span>
                  {title}
                </a>
              )}
              {key === "tmux" && (
                <>
                  <SessionNavButton />
                  <RecentSessionLinks />
                </>
              )}
            </React.Fragment>
          ))}
        </nav>
      </aside>
      <main>
        <header
          ref={topbarRef}
          className={`topbar${view === "work" ? " workspace-topbar" : ""}`}
        >
          <h1 id="page-title" className="topbar-title">
            {pageTitle}
          </h1>
          <div className="topbar-account">
            {!sessionOpen && (
              <span className="sync-indicator">
                <span className={`dot ${query.isError ? "" : "green"}`} />
                {query.isFetching && <>Refreshing… · </>}
                {receivedAt ? (
                  <span id="data-received-age">
                    Received <ElapsedTime since={receivedAt} />
                  </span>
                ) : (
                  "Awaiting data"
                )}
              </span>
            )}
            {!sessionOpen &&
              view !== "settings" &&
              view !== "documents" &&
              view !== "plans" && (
                <button
                  id={`refresh-${view}`}
                  type="button"
                  className="secondary small"
                  disabled={manualRefreshing || query.isFetching}
                  aria-busy={manualRefreshing || query.isFetching}
                  onClick={() => void refreshDashboard()}
                >
                  <span aria-hidden="true">↻</span>{" "}
                  {manualRefreshing || query.isFetching
                    ? "Refreshing…"
                    : "Refresh"}
                </button>
              )}
            <AgentInbox />
            <RemindersButton />
            <button
              id="nav-settings"
              type="button"
              className="header-settings-button"
              aria-label="Settings"
              title="Settings"
              aria-current={
                view === "settings" && !sessionOpen ? "page" : undefined
              }
              onClick={() => {
                closeSessionPanels();
                setView("settings");
              }}
            >
              <span className="hero-cog-6-tooth size-5" aria-hidden="true" />
            </button>
            {(d?.session.username || d?.session.email) && (
              <UserMenu
                username={d.session.username || d.session.email}
                admin={d.session.admin}
                firstName={d.session.first_name}
                lastName={d.session.last_name}
                editProfile={editProfile}
              />
            )}
          </div>
        </header>
        <div
          className={view === "settings" ? "content" : "content content-inset"}
        >
          {(notice || query.error) && (
            <div role="status" className="notice">
              {query.error?.message || notice}
            </div>
          )}
          {query.isPending ? (
            <div className="empty">
              <h2>Loading your workspace…</h2>
            </div>
          ) : !d ? (
            <div className="empty">
              <h2>Could not load the workspace</h2>
              <button onClick={refresh}>Try again</button>
            </div>
          ) : (
            <>
              {view === "work" && <>{checkoutPanel()}</>}
              {view === "pullRequests" && pullRequestsPanel()}
              {view === "tmux" && <TmuxSessions />}
              {view === "documents" && <DocumentsView />}
              {view === "plans" && (
                <PlansView
                  tab={(route.view === "plans" && route.tab) || "queue"}
                  planId={route.view === "plans" ? route.planId : undefined}
                  onRoute={(next, options) =>
                    navigate(routePath({ view: "plans", ...next }), options)
                  }
                  summary={
                    <div className="stats plan-stats">
                      <div>
                        <small>IN DEVELOPMENT</small>
                        <strong>
                          {
                            d.items.filter((i) => i.status === "in_development")
                              .length
                          }
                        </strong>
                      </div>
                      <div>
                        <small>IN REVIEW</small>
                        <strong>
                          {
                            d.items.filter((i) =>
                              [
                                "awaiting_reviews",
                                "reviews_returned",
                                "addressing_reviews",
                                "awaiting_human_approval",
                              ].includes(i.status),
                            ).length
                          }
                        </strong>
                      </div>
                      <div>
                        <small>RESERVED CHECKOUTS</small>
                        <strong>
                          {d.reservations.filter((r) => !r.releasedAt).length}
                          <span> / {d.checkouts.length}</span>
                        </strong>
                      </div>
                      <div id="approved-pr-checkouts-count">
                        <small>APPROVED PR CHECKOUTS</small>
                        <strong>
                          {d.checkouts.filter(checkoutPrApproved).length}
                        </strong>
                      </div>
                    </div>
                  }
                />
              )}
              {view === "guide" && (
                <React.Suspense
                  fallback={<p role="status">Loading the user guide…</p>}
                >
                  <UserGuide sectionPaths />
                </React.Suspense>
              )}
              {view === "tickets" && (
                <>
                  <div
                    ref={ticketsBar}
                    className="terminal-view-tabs settings-tabs tickets-tab-bar sticky-tab-bar"
                    role="tablist"
                    aria-label="Ticket views"
                  >
                    {["tracked", "search"].map((tab, index) => (
                      <button
                        key={tab}
                        id={`tickets-${tab}-tab`}
                        role="tab"
                        aria-selected={ticketsTab === tab}
                        aria-controls={`tickets-${tab}-panel`}
                        tabIndex={ticketsTab === tab ? 0 : -1}
                        onClick={() => setTicketsTab(tab)}
                        onKeyDown={(event) => {
                          if (
                            ![
                              "ArrowLeft",
                              "ArrowRight",
                              "Home",
                              "End",
                            ].includes(event.key)
                          )
                            return;
                          event.preventDefault();
                          const next =
                            event.key === "Home"
                              ? "tracked"
                              : event.key === "End"
                                ? "search"
                                : index === 0
                                  ? "search"
                                  : "tracked";
                          setTicketsTab(next);
                          document
                            .getElementById(`tickets-${next}-tab`)
                            ?.focus();
                        }}
                      >
                        {tab === "tracked" ? (
                          "Tracked Tickets"
                        ) : (
                          <>
                            <LinkIcon kind="ticket" />
                            Search
                          </>
                        )}
                      </button>
                    ))}
                  </div>
                  <div
                    id="tickets-search-panel"
                    role="tabpanel"
                    aria-labelledby="tickets-search-tab"
                    hidden={ticketsTab !== "search"}
                  >
                    <section className="panel ticket-search-panel">
                      <h2>Ticket Search</h2>
                      <p className="muted">
                        Find a ticket, then choose to track it.
                      </p>
                      <form
                        className="actions"
                        onSubmit={(event) => {
                          event.preventDefault();
                          void searchLinear(linearTerm.trim());
                        }}
                      >
                        <input
                          aria-label="Search Linear"
                          placeholder="Ticket ID or keywords…"
                          value={linearTerm}
                          onChange={(event) => {
                            setTicketSearchActive(true);
                            setLinearTerm(event.target.value);
                          }}
                        />
                        <button
                          aria-busy={busy || linearSearch.isFetching}
                          disabled={
                            busy ||
                            linearSearch.isFetching ||
                            (!linearTerm.trim() && !hasTicketSearchFilters)
                          }
                        >
                          Search
                        </button>
                        {ticketSearchActive && (
                          <button
                            id="close-ticket-search-results"
                            type="button"
                            className="quiet small"
                            aria-label="Close results"
                            title="Close results"
                            onClick={() => {
                              if (linearSearchTimer.current)
                                clearTimeout(linearSearchTimer.current);
                              setTicketSearchActive(false);
                            }}
                          >
                            ×
                          </button>
                        )}
                      </form>
                      <div
                        className="ticket-search-filter-bar"
                        role="group"
                        aria-label="Ticket search filters"
                      >
                        {(
                          [
                            {
                              kind: "team",
                              label: "Team",
                              field: "teamPrefixes",
                            },
                            {
                              kind: "assignee",
                              label: "Assignee",
                              field: "assigneeIds",
                            },
                            {
                              kind: "cycle",
                              label: "Cycle",
                              field: "cycleIds",
                            },
                            {
                              kind: "status",
                              label: "Status",
                              field: "statusIds",
                            },
                          ] as const
                        ).map(({ kind, label, field }) => (
                          <TicketSearchFilter
                            key={
                              kind === "team" || kind === "assignee"
                                ? kind
                                : `${kind}-${ticketSearchFilters.teamPrefixes.join(",")}`
                            }
                            kind={kind}
                            label={label}
                            teamPrefixes={ticketSearchFilters.teamPrefixes}
                            selected={ticketSearchFilters[field]}
                            onChange={(ids) => {
                              setTicketSearchFilters((current) => ({
                                ...current,
                                [field]: ids,
                                ...(kind === "team"
                                  ? { cycleIds: [], statusIds: [] }
                                  : {}),
                              }));
                              setTicketSearchActive(true);
                              setTrackedCursor(undefined);
                              setLinearRequest({ term: linearTerm.trim() });
                              if (linearSearchTimer.current)
                                clearTimeout(linearSearchTimer.current);
                            }}
                          />
                        ))}
                        <FilterCountChip
                          id="clear-ticket-search-filters"
                          count={
                            Object.values(ticketSearchFilters).filter(
                              (ids) => ids.length > 0,
                            ).length
                          }
                          clearLabel="Clear filters"
                          onClear={() => {
                            setTicketSearchFilters({
                              teamPrefixes: [],
                              assigneeIds: [],
                              cycleIds: [],
                              statusIds: [],
                            });
                            setTicketSearchActive(true);
                            setTrackedCursor(undefined);
                            setLinearRequest({ term: linearTerm.trim() });
                          }}
                        />
                        <small>
                          Select any values in each filter. Selected filters
                          combine.
                        </small>
                      </div>
                      <JumpToFilters id="ticket-search-jump-to-filters" />
                      {ticketSearchActive &&
                        (!!linearTerm.trim() || hasTicketSearchFilters) &&
                        [
                          {
                            key: "tracked",
                            title: "Tracked tickets",
                            search: trackedSearch,
                          },
                          {
                            key: "linear",
                            title: "Live Linear results",
                            search: linearSearch,
                          },
                        ].map(({ key, title, search: results }) => {
                          const waiting =
                            linearTerm.trim() !== linearRequest.term;
                          const result = waiting ? undefined : results.data;
                          return (
                            <section
                              className="ticket-search-results"
                              key={key}
                              aria-labelledby={`ticket-search-${key}-heading`}
                            >
                              <h3 id={`ticket-search-${key}-heading`}>
                                {title}
                              </h3>
                              {(waiting || results.isFetching) && (
                                <p role="status">Searching…</p>
                              )}
                              {!waiting && results.isError && (
                                <p role="alert">{results.error.message}</p>
                              )}
                              {result?.nodes.length === 0 &&
                                !results.isFetching && (
                                  <p>No matching tickets.</p>
                                )}
                              {result?.nodes.map((ticket) => {
                                const trackedId = ticket.trackedTicketId;
                                return (
                                  <div
                                    className="actions ticket-search-result"
                                    key={ticket.id}
                                  >
                                    <TicketLink ticket={ticket} to={false}>
                                      <strong>{ticket.identifier}</strong>
                                    </TicketLink>
                                    <div className="ticket-search-result-content">
                                      <span>{ticket.title}</span>
                                      {ticket.parent && (
                                        <p className="ticket-search-result-parent">
                                          Subtask of{" "}
                                          <TicketLink
                                            ticket={ticket.parent}
                                            to={false}
                                          />
                                        </p>
                                      )}
                                      {key === "linear" && (
                                        <dl className="ticket-search-result-meta">
                                          <div>
                                            <dt>Assignee</dt>
                                            <dd>
                                              {ticket.assignee?.displayName ||
                                                ticket.assignee?.name ||
                                                "Unassigned"}
                                            </dd>
                                          </div>
                                          <div>
                                            <dt>Cycle</dt>
                                            <dd>
                                              {ticket.cycle?.name ||
                                                (ticket.cycle?.number != null
                                                  ? `Cycle ${ticket.cycle.number}`
                                                  : "No cycle")}
                                            </dd>
                                          </div>
                                          <div>
                                            <dt>Status</dt>
                                            <dd>
                                              {ticket.state?.name || "Unknown"}
                                            </dd>
                                          </div>
                                        </dl>
                                      )}
                                    </div>
                                    <button
                                      aria-busy={busy}
                                      disabled={busy}
                                      onClick={() => {
                                        if (trackedId) {
                                          showTrackedTicket(ticket.identifier);
                                          return;
                                        }
                                        void run(async () => {
                                          await unwrap(
                                            rpc.trackLinearTicket({
                                              headers: headers(),
                                              input: { issueId: ticket.id },
                                            }),
                                          );
                                          void cache.invalidateQueries({
                                            queryKey: ["ticket-search"],
                                          });
                                          showTrackedTicket(ticket.identifier);
                                        }, "Ticket added to workspace");
                                      }}
                                    >
                                      {trackedId
                                        ? "Show tracked ticket"
                                        : "Track ticket"}
                                    </button>
                                    {trackedId && (
                                      <button
                                        type="button"
                                        className="quiet small"
                                        aria-label={`View ${ticket.identifier} in Workspace`}
                                        onClick={() =>
                                          openTicketWorkspace(ticket.identifier)
                                        }
                                      >
                                        View in Workspace
                                      </button>
                                    )}
                                  </div>
                                );
                              })}
                              {result?.pageInfo.hasNextPage &&
                                result.pageInfo.endCursor && (
                                  <button
                                    aria-busy={busy || results.isFetching}
                                    disabled={busy || results.isFetching}
                                    onClick={() =>
                                      key === "tracked"
                                        ? setTrackedCursor(
                                            result.pageInfo.endCursor!,
                                          )
                                        : setLinearRequest({
                                            term: result.term,
                                            afterCursor:
                                              result.pageInfo.endCursor!,
                                          })
                                    }
                                  >
                                    Next results
                                  </button>
                                )}
                            </section>
                          );
                        })}
                    </section>
                  </div>
                  <div
                    id="tickets-tracked-panel"
                    role="tabpanel"
                    aria-labelledby="tickets-tracked-tab"
                    hidden={ticketsTab !== "tracked"}
                  >
                    <section className="panel checkout-panel">
                      <div className="toolbar toolbar-start">
                        <h2>
                          <RowCount
                            shown={d.ticketPage.count ?? 0}
                            total={d.ticketPage.total ?? 0}
                            filtering={
                              !!(
                                search ||
                                ticketIdentifier ||
                                ticketLinearStatus ||
                                ticketCycle ||
                                ticketArchived ||
                                ticketHasCheckout
                              )
                            }
                            noun="ticket"
                          />
                        </h2>
                        <div className="filters">
                          <FilterCountChip
                            id="clear-ticket-filters"
                            count={
                              [
                                search,
                                ticketIdentifier,
                                ticketLinearStatus,
                                ticketCycle,
                                ticketArchived,
                                ticketHasCheckout,
                              ].filter(Boolean).length
                            }
                            clearLabel="Clear filters"
                            onClear={() => {
                              setSearch("");
                              setTicketIdentifier("");
                              setTicketLinearStatus("");
                              setTicketCycle("");
                              setTicketArchived("");
                              setTicketHasCheckout("");
                              setOffset(0);
                            }}
                          />
                          <input
                            id="tickets-identifier-filter"
                            type="search"
                            aria-label="Filter by Linear ticket ID"
                            placeholder="Filter by ticket ID…"
                            value={ticketIdentifier}
                            onChange={(e) => {
                              setTicketIdentifier(e.target.value);
                              setOffset(0);
                            }}
                          />
                          <input
                            id="tickets-text-filter"
                            type="search"
                            aria-label="Filter by ticket title or description"
                            placeholder="Filter by title or description…"
                            value={search}
                            onChange={(e) => {
                              setSearch(e.target.value);
                              setOffset(0);
                            }}
                          />
                          <select
                            id="filter-ticket-linear-status"
                            aria-label="Filter status"
                            value={ticketLinearStatus}
                            onChange={(event) => {
                              setTicketLinearStatus(event.target.value);
                              setOffset(0);
                            }}
                          >
                            <option value="">All statuses</option>
                            {d.ticketPage.linearStatuses.map((status) => (
                              <option key={status} value={status}>
                                {status}
                              </option>
                            ))}
                          </select>
                          <select
                            id="filter-ticket-cycle"
                            aria-label="Filter cycle"
                            value={ticketCycle}
                            onChange={(event) => {
                              setTicketCycle(event.target.value);
                              setOffset(0);
                            }}
                          >
                            <option value="">All cycles</option>
                            <option value="__none__">No cycle</option>
                            {d.ticketPage.cycleOptions.map((cycle) => (
                              <option key={cycle} value={cycle}>
                                {cycle}
                              </option>
                            ))}
                          </select>
                          <select
                            id="filter-ticket-archived"
                            aria-label="Filter archived tickets"
                            value={ticketArchived}
                            onChange={(event) => {
                              setTicketArchived(event.target.value);
                              setOffset(0);
                            }}
                          >
                            <option value="">Archived: Not specified</option>
                            <option value="true">Archived</option>
                            <option value="false">Not archived</option>
                          </select>
                          <select
                            id="filter-ticket-has-checkout"
                            aria-label="Filter tickets by reserved checkout"
                            value={ticketHasCheckout}
                            onChange={(event) => {
                              setTicketHasCheckout(event.target.value);
                              setOffset(0);
                            }}
                          >
                            <option value="">Checkout: Not specified</option>
                            <option value="true">Checkout: Reserved</option>
                            <option value="false">No checkout</option>
                          </select>
                        </div>
                      </div>
                      <JumpToFilters id="tickets-jump-to-filters" />
                      <CheckoutJumpBar
                        checkouts={ticketRows.flatMap(({ checkout }) =>
                          checkout
                            ? [
                                {
                                  anchor: `tickets-checkout-${checkout.id}`,
                                  label:
                                    checkout.title ||
                                    checkout.path
                                      .split("/")
                                      .filter(Boolean)
                                      .at(-1) ||
                                    checkout.path,
                                },
                              ]
                            : [],
                        )}
                      />
                      {filtered.length ? (
                        <TableScroll>
                          <table id="tickets-table">
                            <thead>
                              <tr className="table-reset-sorting-row">
                                <th colSpan={columns.length}>
                                  {ticketSorts.length > 0 && (
                                    <button
                                      id="reset-tickets-sorting"
                                      type="button"
                                      className="secondary small"
                                      onClick={() => {
                                        setTicketSorts([]);
                                        setOffset(0);
                                      }}
                                    >
                                      Reset sorting
                                    </button>
                                  )}
                                  <small>
                                    Shift-click a column heading to sort by
                                    multiple columns. Numbers show sort
                                    precedence.
                                  </small>
                                </th>
                              </tr>
                              <tr>
                                {columns.map((column) => (
                                  <th
                                    key={column.id}
                                    aria-sort={ticketAriaSort(column.id)}
                                  >
                                    {column.header}
                                  </th>
                                ))}
                              </tr>
                            </thead>
                            <tbody>
                              {ticketRows.map((row) => (
                                <React.Fragment
                                  key={`${row.ticket.id}:${row.checkout?.id ?? ""}`}
                                >
                                  <tr
                                    id={
                                      row.checkout
                                        ? `tickets-checkout-${row.checkout.id}`
                                        : undefined
                                    }
                                  >
                                    {columns.map((column) => (
                                      <td
                                        key={column.id}
                                        className={`ticket-col-${column.id}`}
                                      >
                                        {column.cell(row)}
                                      </td>
                                    ))}
                                  </tr>
                                  {row.last &&
                                    historyOpen(`ticket-${row.ticket.id}`) && (
                                      <tr>
                                        <td
                                          className="checkout-detail-cell"
                                          colSpan={columns.length}
                                        >
                                          {workItemHistory(
                                            ticketItemIds(row.ticket),
                                            "Work items associated with this ticket",
                                            "Each work item’s history follows it across checkouts.",
                                          )}
                                        </td>
                                      </tr>
                                    )}
                                </React.Fragment>
                              ))}
                            </tbody>
                          </table>
                        </TableScroll>
                      ) : (
                        <div className="empty">
                          <div className="empty-icon">◫</div>
                          <h3>
                            {search ||
                            ticketIdentifier ||
                            ticketCycle ||
                            ticketLinearStatus ||
                            ticketArchived ||
                            ticketHasCheckout ||
                            d.tickets.length
                              ? "No matching tickets"
                              : "Your next project starts here"}
                          </h3>
                          <p>
                            {search ||
                            ticketIdentifier ||
                            ticketCycle ||
                            ticketLinearStatus ||
                            ticketArchived ||
                            ticketHasCheckout ||
                            d.tickets.length
                              ? "Try another search or adjust the filters."
                              : "Connect Linear in Settings, then search for tickets to track. Add directories in Settings to discover your repositories."}
                          </p>
                          {!search &&
                            !ticketIdentifier &&
                            !ticketCycle &&
                            !ticketLinearStatus &&
                            !ticketArchived &&
                            !ticketHasCheckout &&
                            !d.tickets.length && (
                              <button
                                className="secondary"
                                onClick={() => {
                                  setSettingsTab("linear");
                                }}
                              >
                                Set up Linear →
                              </button>
                            )}
                        </div>
                      )}
                      <nav
                        className="actions table-pager"
                        aria-label="Ticket pagination"
                      >
                        <button
                          className="secondary"
                          aria-busy={query.isFetching}
                          disabled={offset === 0 || query.isFetching}
                          onClick={() => setOffset(Math.max(0, offset - 25))}
                        >
                          Previous
                        </button>
                        <span aria-live="polite">
                          {query.isFetching
                            ? "Loading tickets…"
                            : d.ticketPage.count
                              ? `${offset + 1}–${offset + filtered.length} of ${d.ticketPage.count}`
                              : "0 tickets"}
                        </span>
                        <button
                          className="secondary"
                          aria-busy={query.isFetching}
                          disabled={!d.ticketPage.hasMore || query.isFetching}
                          onClick={() => setOffset(offset + 25)}
                        >
                          Next
                        </button>
                      </nav>
                    </section>
                  </div>
                </>
              )}
              {view === "checkouts" && (
                <>
                  <div
                    className="checkouts-button-bar sticky-tab-bar"
                    ref={checkoutsBar}
                  >
                    <div
                      className="terminal-view-tabs settings-tabs"
                      role="tablist"
                      aria-label="Checkouts"
                    >
                      {checkoutTabs.map(({ id, label }, index) => (
                        <button
                          key={id}
                          id={`checkouts-${id}-tab`}
                          type="button"
                          role="tab"
                          aria-selected={checkoutsTab === id}
                          aria-controls={`checkouts-${id}-panel`}
                          tabIndex={checkoutsTab === id ? 0 : -1}
                          onClick={() => setCheckoutsTab(id)}
                          onKeyDown={(event) => {
                            if (
                              ![
                                "ArrowLeft",
                                "ArrowRight",
                                "Home",
                                "End",
                              ].includes(event.key)
                            )
                              return;
                            event.preventDefault();
                            const next =
                              event.key === "Home"
                                ? 0
                                : event.key === "End"
                                  ? checkoutTabs.length - 1
                                  : (index +
                                      (event.key === "ArrowRight" ? 1 : -1) +
                                      checkoutTabs.length) %
                                    checkoutTabs.length;
                            setCheckoutsTab(checkoutTabs[next].id);
                            document
                              .getElementById(
                                `checkouts-${checkoutTabs[next].id}-tab`,
                              )
                              ?.focus();
                          }}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                    <div className="actions checkout-picker-actions">
                      <button
                        id="add-checkout"
                        type="button"
                        className="secondary"
                        onClick={() => setAddingCheckout(true)}
                      >
                        Add checkout
                      </button>
                      <button
                        id="clone-repository"
                        type="button"
                        className="secondary create-checkout-button"
                        onClick={() => setCreatingCheckout(true)}
                      >
                        + Clone repository
                      </button>
                    </div>
                  </div>
                  {checkoutsTab === "checkouts" && (
                    <div
                      id="checkouts-checkouts-panel"
                      role="tabpanel"
                      aria-labelledby="checkouts-checkouts-tab"
                    >
                      {checkoutPanel()}
                    </div>
                  )}
                  {checkoutsTab === "removed" && (
                    <section
                      className="panel removed-checkouts"
                      id="checkouts-removed-panel"
                      role="tabpanel"
                      aria-labelledby="checkouts-removed-tab"
                    >
                      <div className="toolbar">
                        <h2>Removed Checkouts ({d.removedCheckouts.length})</h2>
                      </div>
                      {d.removedCheckouts.length === 0 && (
                        <div className="empty">
                          <p>No removed checkouts.</p>
                        </div>
                      )}
                      {d.removedCheckouts.map((checkout) => (
                        <div className="root-row" key={checkout.id}>
                          <span className="checkout-copy-value">
                            <code>{checkout.path}</code>
                            <CopyIconButton
                              text={checkout.path}
                              label={`Copy path ${checkout.path}`}
                              tooltip="Copy path"
                            />
                          </span>
                          <button
                            id={`restore-checkout-${checkout.id}`}
                            className="secondary small"
                            aria-busy={busy}
                            disabled={busy}
                            onClick={() =>
                              void run(
                                () =>
                                  unwrap(
                                    rpc.restoreCheckout({
                                      headers: headers(),
                                      input: { checkoutId: checkout.id },
                                    }),
                                  ),
                                "Checkout restored",
                              )
                            }
                          >
                            Restore
                          </button>
                        </div>
                      ))}
                    </section>
                  )}
                </>
              )}
              {view === "settings" && (
                <div className="settings-page">
                  <div
                    ref={settingsBar}
                    className="terminal-view-tabs settings-tabs sticky-tab-bar"
                    role="tablist"
                    aria-label="Settings"
                  >
                    {settingsTabs.map(({ id: tab, label }, index) => (
                      <button
                        key={tab}
                        id={`settings-${tab}-tab`}
                        type="button"
                        role="tab"
                        aria-selected={settingsTab === tab}
                        aria-controls={`settings-${tab}-panel`}
                        tabIndex={settingsTab === tab ? 0 : -1}
                        onClick={() => setSettingsTab(tab)}
                        onKeyDown={(event) => {
                          if (
                            ![
                              "ArrowLeft",
                              "ArrowRight",
                              "Home",
                              "End",
                            ].includes(event.key)
                          )
                            return;
                          event.preventDefault();
                          const nextIndex =
                            event.key === "Home"
                              ? 0
                              : event.key === "End"
                                ? settingsTabs.length - 1
                                : (index +
                                    (event.key === "ArrowRight" ? 1 : -1) +
                                    settingsTabs.length) %
                                  settingsTabs.length;
                          const next = settingsTabs[nextIndex].id;
                          setSettingsTab(next);
                          document
                            .getElementById(`settings-${next}-tab`)
                            ?.focus();
                        }}
                      >
                        {label}
                      </button>
                    ))}
                  </div>
                  <section
                    className="panel settings-panel"
                    id="settings-roots-panel"
                    role="tabpanel"
                    aria-labelledby="settings-roots-tab"
                    hidden={settingsTab !== "roots"}
                  >
                    <div className="toolbar">
                      <div className="stack-tight">
                        <h2>Directories</h2>
                        <p className="scan-roots-description muted">
                          Directories are scanned for git repositories
                        </p>
                      </div>
                      <div className="actions">
                        <button
                          className="secondary"
                          aria-busy={busy}
                          disabled={busy}
                          onClick={() =>
                            run(
                              () => unwrap(rpc.rescan({ headers: headers() })),
                              "Checkout sync complete",
                            )
                          }
                        >
                          ↻ Start scan
                        </button>
                        <button className="secondary" onClick={addRoot}>
                          + Add directory
                        </button>
                      </div>
                    </div>
                    {d.roots.length ? (
                      d.roots.map((r) => (
                        <div className="root-row" key={r.id}>
                          <div>
                            <span className="checkout-copy-value">
                              <code>{r.path}</code>
                              <CopyIconButton
                                text={r.path}
                                label={`Copy path ${r.path}`}
                                tooltip="Copy path"
                              />
                            </span>
                            <small>{r.error || date(r.scannedAt)}</small>
                          </div>
                          <div className="actions">
                            <button
                              className="quiet"
                              onClick={() =>
                                setDialog({
                                  title: "Remove scan root",
                                  description: `${r.path}. Historical checkouts and reservations are retained.`,
                                  submit: "Remove root",
                                  onSubmit: () =>
                                    unwrap(
                                      rpc.removeScanRoot({
                                        headers: headers(),
                                        input: { id: r.id },
                                      }),
                                    ),
                                })
                              }
                            >
                              Remove
                            </button>
                          </div>
                        </div>
                      ))
                    ) : (
                      <div className="empty">
                        <p>
                          Add a parent folder containing your GitHub
                          repositories.
                        </p>
                      </div>
                    )}
                  </section>
                  <div
                    id="settings-guide-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-guide-tab"
                    hidden={settingsTab !== "guide"}
                    tabIndex={0}
                  >
                    {settingsTab === "guide" && (
                      <React.Suspense
                        fallback={<p role="status">Loading the user guide…</p>}
                      >
                        <UserGuide />
                      </React.Suspense>
                    )}
                  </div>
                  <div
                    id="settings-prompt-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-prompt-tab"
                    hidden={settingsTab !== "prompt"}
                    tabIndex={0}
                  >
                    <PromptSettings />
                  </div>
                  <div
                    id="settings-skills-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-skills-tab"
                    hidden={settingsTab !== "skills"}
                    tabIndex={0}
                  >
                    <SkillSettings />
                  </div>
                  <div
                    id="settings-harnesses-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-harnesses-tab"
                    hidden={settingsTab !== "harnesses"}
                    tabIndex={0}
                  >
                    <HarnessSettings />
                  </div>
                  <div
                    id="settings-models-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-models-tab"
                    hidden={settingsTab !== "models"}
                    tabIndex={0}
                  >
                    <AgentProfileSettings
                      settings={d.agentSettings}
                      reviewCheckHarness={d.reviewCheck?.harness ?? null}
                      skills={skills.data ?? []}
                    />
                  </div>
                  <div
                    id="settings-terminal-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-terminal-tab"
                    hidden={settingsTab !== "terminal"}
                    tabIndex={0}
                  >
                    <TerminalSettings />
                  </div>
                  <div
                    id="settings-tmux-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-tmux-tab"
                    hidden={settingsTab !== "tmux"}
                    tabIndex={0}
                  >
                    <TmuxSettings />
                  </div>
                  <div
                    id="settings-session-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-session-tab"
                    hidden={settingsTab !== "session"}
                    tabIndex={0}
                  >
                    <SessionSettings
                      admin={!!d?.session.admin}
                      choice={d?.session.idle_timeout_minutes ?? null}
                      onSaved={() => void query.refetch()}
                    />
                  </div>
                  <div
                    id="settings-refresh-panel"
                    className="settings-panel"
                    role="tabpanel"
                    aria-labelledby="settings-refresh-tab"
                    hidden={settingsTab !== "refresh"}
                    tabIndex={0}
                  >
                    <RefreshSettings />
                  </div>
                  {(
                    [
                      ["linear", "linear"],
                      ["git", "github"],
                    ] as const
                  ).map(([tab, name]) => (
                    <div
                      key={tab}
                      id={`settings-${tab}-panel`}
                      className="settings-panel"
                      role="tabpanel"
                      aria-labelledby={`settings-${tab}-tab`}
                      hidden={settingsTab !== tab}
                      tabIndex={0}
                    >
                      <div className="settings-grid">
                        {(() => {
                          const integration =
                            name === "linear"
                              ? {
                                  status: d.session.linear.status,
                                  error: d.session.linear.error,
                                  syncedAt: d.session.linear.synced_at,
                                  workspace: d.integrations.find(
                                    (i) => i.name === "linear",
                                  )?.workspace,
                                }
                              : d.integrations.find((i) => i.name === name);
                          return (
                            <section
                              className="panel integration-card"
                              key={name}
                            >
                              <div className="section-heading">
                                <h2>
                                  {name === "linear" ? "Linear" : "GitHub"}
                                </h2>
                                <Badge
                                  tone={
                                    integration?.status === "connected"
                                      ? "green"
                                      : "neutral"
                                  }
                                >
                                  {integration?.status || "Not connected"}
                                </Badge>
                              </div>
                              <p>
                                {name === "linear"
                                  ? "Search Linear on demand and choose tickets to track."
                                  : "Observe PRs, review decisions, and merges using your existing gh login."}
                              </p>
                              {name === "linear" && (
                                <p className="muted">
                                  Choose a personal API key or OAuth. Active
                                  method:{" "}
                                  {d.session.linear.auth_type === "api_key"
                                    ? "Personal API key"
                                    : d.session.linear.auth_type === "oauth"
                                      ? "OAuth"
                                      : "None"}
                                  .
                                </p>
                              )}
                              {name === "linear" && (
                                <p className="muted" id="linear-workspace">
                                  Workspace for ticket links:{" "}
                                  {integration?.workspace
                                    ? `linear.app/${integration.workspace}`
                                    : "not set"}
                                </p>
                              )}
                              {name !== "linear" && (
                                <small>
                                  Last sync: {date(integration?.syncedAt)}
                                </small>
                              )}
                              {integration?.error && (
                                <p className="error">{integration.error}</p>
                              )}
                              <div className="actions">
                                {name === "linear" ? (
                                  <>
                                    <button
                                      id="linear-workspace-settings"
                                      className="secondary"
                                      onClick={() =>
                                        configureWorkspace(
                                          integration?.workspace,
                                        )
                                      }
                                    >
                                      Workspace
                                    </button>
                                    <button
                                      className="secondary"
                                      onClick={configureApiKey}
                                    >
                                      Use personal API key
                                    </button>
                                    {d.session.admin && (
                                      <button
                                        className="secondary"
                                        onClick={configure}
                                      >
                                        OAuth app settings
                                      </button>
                                    )}
                                    <form
                                      method="post"
                                      action="/integrations/linear/connect"
                                    >
                                      <input
                                        type="hidden"
                                        name="_csrf_token"
                                        value={
                                          document.querySelector<HTMLMetaElement>(
                                            'meta[name="csrf-token"]',
                                          )?.content || ""
                                        }
                                      />
                                      <button>Connect with OAuth ↗</button>
                                    </form>
                                  </>
                                ) : (
                                  <button
                                    aria-busy={busy}
                                    disabled={busy}
                                    onClick={() =>
                                      run(
                                        () =>
                                          unwrap(
                                            rpc.syncGithub({
                                              headers: headers(),
                                            }),
                                          ),
                                        "GitHub observations updated",
                                      )
                                    }
                                  >
                                    Check connection & sync
                                  </button>
                                )}
                              </div>
                              {name === "github" && (
                                <RepositoryIdentities
                                  repositories={d.repositories}
                                />
                              )}
                              {name === "github" && (
                                <p className="footnote">
                                  If needed, run <code>gh auth login</code> in
                                  your terminal.
                                </p>
                              )}
                            </section>
                          );
                        })()}
                        {name === "github" && (
                          <section
                            id="github-pr-assessment-agent"
                            className="panel integration-card"
                          >
                            <div className="section-heading">
                              <h2>Pull Request Assessment</h2>
                            </div>
                            <p>
                              The agent that assesses review feedback, failed
                              checks, and merge conflicts in a PR health check.
                              Its model and effort are in Settings → Models.
                            </p>
                            <ReviewCheckAgent
                              id="github-review-check-agent"
                              legend="Run with"
                              harnessKey={d.reviewCheck?.harness ?? null}
                            />
                          </section>
                        )}
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </>
          )}
        </div>
      </main>
      {descriptionTicket && (
        <React.Suspense fallback={null}>
          <TicketDescription
            ticket={descriptionTicket}
            busy={busy}
            refresh={() =>
              void run(
                () =>
                  unwrap(
                    rpc.refreshLinearTicket({
                      headers: headers(),
                      input: { ticketId: descriptionTicket.id },
                    }),
                  ),
                "Linear ticket refreshed",
              )
            }
            close={() => setDescriptionTicketId(null)}
          />
        </React.Suspense>
      )}
      {(workspaceTicket || creatingCheckout || addingCheckout || cloneTarget) &&
        d && (
          <TicketWorkspace
            ticket={workspaceTicket || undefined}
            mode={cloneTarget ? "checkout" : addingCheckout ? "add" : "create"}
            initialPath={cloneTarget?.path}
            dashboard={d}
            close={() => {
              setWorkspaceTicket(null);
              setCreatingCheckout(false);
              setAddingCheckout(false);
              setCloneTarget(null);
            }}
            done={refresh}
          />
        )}
      {showScanRootPicker && (
        <ScanRootPicker
          close={() => setShowScanRootPicker(false)}
          done={refresh}
        />
      )}
      {reserveCheckout && (
        <ReserveExisting
          checkout={reserveCheckout}
          close={() => setReserveCheckout(null)}
          done={() => {
            clearUnreservedFilter();
            refresh();
          }}
        />
      )}
      {addTicketsItem && (
        <ReserveExisting
          workItem={addTicketsItem}
          close={() => setAddTicketsItem(null)}
          done={refresh}
        />
      )}
      {primaryTicketItem && (
        <ReserveExisting
          workItem={primaryTicketItem.item}
          branch={primaryTicketItem.branch}
          currentTicket={
            d?.tickets.find((t) => t.id === primaryTicketItem.item.ticketId)
              ?.identifier
          }
          primary
          close={() => setPrimaryTicketItem(null)}
          done={refresh}
        />
      )}
      {dialog && (
        <Modal config={dialog} close={() => setDialog(null)} done={refresh} />
      )}
      <ReminderAlerts />
      <CommentViewer />
    </div>,
  );
}
const client = new QueryClient({
  defaultOptions: {
    queries: {
      retry: 1,
      staleTime: 30_000,
      refetchOnWindowFocus: true,
      refetchIntervalInBackground: false,
    },
  },
});
startIdleLogout();
redirectLegacyLocation();

createRoot(document.getElementById("app")!).render(
  <React.StrictMode>
    <QueryClientProvider client={client}>
      <App />
    </QueryClientProvider>
  </React.StrictMode>,
);

function WorkspaceLayoutIcon({ layout }: { layout: "table" | "cards" }) {
  return (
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
      {layout === "table" ? (
        <>
          <rect x="3" y="4" width="18" height="16" rx="2" />
          <path d="M3 9.5h18M3 14.5h18M9 9.5V20" />
        </>
      ) : (
        <>
          <rect x="3" y="3" width="7.5" height="7.5" rx="1.5" />
          <rect x="13.5" y="3" width="7.5" height="7.5" rx="1.5" />
          <rect x="3" y="13.5" width="7.5" height="7.5" rx="1.5" />
          <rect x="13.5" y="13.5" width="7.5" height="7.5" rx="1.5" />
        </>
      )}
    </svg>
  );
}
