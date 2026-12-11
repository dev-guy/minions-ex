import type { QueryClient } from "@tanstack/react-query";
import * as rpc from "./ash_rpc";
import { setLinearWorkspace } from "./linear_workspace";
import { harnessesKey, listHarnesses } from "./harnesses";
export { rpc };
export const headers = () => rpc.buildCSRFHeaders();
export async function unwrap<T>(
  promise: Promise<
    | { success: true; data: T }
    | { success: false; errors: { message: string }[] }
  >,
): Promise<T> {
  const result = await promise;
  if (!result.success)
    throw new Error(result.errors.map((e) => e.message).join("\n"));
  return result.data;
}
export async function loadDashboardReference() {
  const h = { headers: headers() };
  const [
    repositories,
    roots,
    integrations,
    session,
    agentSettingRows,
    reviewCheckRows,
  ] = await Promise.all([
    unwrap(
      rpc.listRepositories({
        ...h,
        fields: ["id", "name", "remote", "githubLogin"],
      }),
    ),
    unwrap(
      rpc.listScanRoots({
        ...h,
        fields: ["id", "path", "enabled", "error", "scannedAt"],
      }),
    ),
    unwrap(
      rpc.listIntegrations({
        ...h,
        fields: ["id", "name", "status", "error", "syncedAt", "workspace"],
      }),
    ),
    unwrap(rpc.userSession(h)),
    unwrap(
      rpc.listAgentSettings({
        ...h,
        fields: ["id", "profile", "model", "effort", { harness: ["key"] }],
      }),
    ),
    unwrap(
      rpc.listReviewCheckSettings({ ...h, fields: ["harness", "skillPath"] }),
    ),
  ]);
  // Each row is one harness's model and effort for one profile.
  const agentSettings = agentSettingRows.map((row) => ({
    id: row.id,
    harness: row.harness.key,
    profile: row.profile,
    model: row.model,
    effort: row.effort,
  }));
  // Which harness runs pull request assessments; a migration creates the row.
  const reviewCheck = reviewCheckRows[0] ?? null;
  setLinearWorkspace(
    integrations.find((integration) => integration.name === "linear")
      ?.workspace,
  );
  return {
    repositories,
    roots,
    integrations,
    session,
    agentSettings,
    reviewCheck,
  };
}
export async function loadWorkspace() {
  const h = { headers: headers() };
  const [checkouts, items, reservations, prs, recommendations, prReports] =
    await Promise.all([
      unwrap(
        rpc.listCheckouts({
          ...h,
          fields: [
            "id",
            "path",
            "title",
            "comment",
            "kind",
            "branch",
            "dirty",
            "localCommits",
            "upstreamGone",
            "available",
            "prUrl",
            "prNumber",
            "prTitle",
            "prBody",
            "prState",
            "prDraft",
            "prError",
            "prReviewDecision",
            "prApprovals",
            "prApprovalSyncedAt",
            "repositoryId",
            "error",
            "observedAt",
            "lastTerminalUsedAt",
            "removedAt",
          ],
        }),
      ),
      unwrap(
        rpc.listWorkItems({
          ...h,
          fields: [
            "id",
            "ticketId",
            {
              additionalTickets: [
                "id",
                "identifier",
                "teamKey",
                "ticketNumber",
                "linearId",
                "title",
                "description",
                "url",
                "linearStatus",
                "cycle",
                "archived",
                "assignee",
                "linearCreatedAt",
                "syncedAt",
              ],
            },
            "repositoryId",
            "status",
            "owner",
            "priority",
            "branch",
            "githubLogin",
            "testing",
            "preparation",
            "preparationError",
          ],
        }),
      ),
      unwrap(
        rpc.listReservations({
          ...h,
          fields: [
            "id",
            "checkoutId",
            "workItemId",
            "releasedAt",
            "insertedAt",
          ],
        }),
      ),
      unwrap(
        rpc.listPullRequests({
          ...h,
          fields: [
            "id",
            "workItemId",
            "number",
            "url",
            "title",
            "state",
            "draft",
            "headSha",
            "head",
            "reviewDecision",
            "syncedAt",
            "error",
          ],
        }),
      ),
      unwrap(rpc.recommendations(h)),
      unwrap(
        rpc.listPrReports({
          ...h,
          fields: [
            "id",
            "url",
            "prHealthCheckedAt",
            "prHealthHeadSha",
            "reviewCheckHasMergeConflicts",
            "reviewCheckChecksPassed",
            "reviewCheckFailedChecks",
            "reviewCheckStatus",
            "reviewCheckStartedAt",
            "reviewCheckText",
            "reviewCheckActionable",
            "reviewCheckReviewers",
            "reviewCheckError",
            "reviewCheckOutput",
            "reviewCheckedAt",
            "reviewCheckLogin",
            "reviewCheckHeadSha",
          ],
        }),
      ),
    ]);
  return { checkouts, items, reservations, prs, recommendations, prReports };
}
type TicketListOptions = {
  identifier?: string;
  linearStatus?: string;
  cycle?: string;
  archived?: boolean;
  hasCheckout?: boolean;
  // Columns in precedence order; a leading "-" sorts descending.
  sort?: string[];
};
export async function loadTicketPage(
  offset: number,
  search: string,
  ticketOptions: TicketListOptions = {},
) {
  const h = { headers: headers() };
  const page = await unwrap(
    rpc.listTickets({
      ...h,
      fields: [
        "id",
        "identifier",
        "teamKey",
        "ticketNumber",
        "linearId",
        "title",
        "description",
        "url",
        "linearStatus",
        "cycle",
        "archived",
        "assignee",
        "linearCreatedAt",
        "syncedAt",
      ],
      input: { search, ...ticketOptions },
      page: { limit: 25, offset, count: true },
    }),
  );
  const [statuses, cycles, all] = await Promise.all([
    unwrap(rpc.ticketStatusOptions({ ...h, fields: ["linearStatus"] })),
    unwrap(rpc.ticketCycleOptions({ ...h, fields: ["cycle"] })),
    // Every tracked ticket, unfiltered, for "X of Y".
    unwrap(
      rpc.listTickets({
        ...h,
        fields: ["id"],
        input: {},
        page: { limit: 1, count: true },
      }),
    ),
  ]);
  return {
    ...page,
    total: all.count ?? page.count,
    cycleOptions: cycles.flatMap((ticket) =>
      ticket.cycle ? [ticket.cycle] : [],
    ),
    linearStatuses: statuses.flatMap((ticket) =>
      ticket.linearStatus ? [ticket.linearStatus] : [],
    ),
  };
}
export async function loadHistory(workItemIds: string[]) {
  const h = { headers: headers() };
  const [cycles, events] = await Promise.all([
    unwrap(
      rpc.listReviewCycles({
        ...h,
        filter: { workItemId: { in: workItemIds } },
        fields: [
          "id",
          "workItemId",
          "sequence",
          "expectedReviewers",
          "manualReviews",
          "insertedAt",
          "completedAt",
        ],
      }),
    ),
    unwrap(
      rpc.listWorkflowEvents({
        ...h,
        filter: { workItemId: { in: workItemIds } },
        fields: [
          "id",
          "workItemId",
          "kind",
          "previousStatus",
          "newStatus",
          "source",
          "actor",
          "rationale",
          "evidence",
          "insertedAt",
        ],
        sort: "-insertedAt",
      }),
    ),
  ]);
  return { cycles, events };
}
export async function loadDashboard(
  cache: QueryClient,
  options: {
    offset: number;
    search: string;
    ticketOptions?: TicketListOptions;
    ticketsVisible: boolean;
    // Work items whose review and activity history is open.
    historyItemIds: string[];
  },
) {
  const {
    offset,
    search,
    ticketsVisible,
    ticketOptions = {},
    historyItemIds,
  } = options;
  const h = { headers: headers() };
  // The New session menus and agent labels read the harness list.
  void cache.prefetchQuery({
    queryKey: harnessesKey,
    queryFn: listHarnesses,
    staleTime: Infinity,
  });
  const [reference, workspace, ticketPage] = await Promise.all([
    cache.fetchQuery({
      queryKey: ["dashboard", "reference"],
      queryFn: loadDashboardReference,
      staleTime: Infinity,
      gcTime: Infinity,
    }),
    cache.fetchQuery({
      queryKey: ["dashboard", "workspace"],
      queryFn: loadWorkspace,
      staleTime: 0,
    }),
    ticketsVisible
      ? cache.fetchQuery({
          queryKey: ["dashboard", "ticket-page", offset, search, ticketOptions],
          queryFn: () => loadTicketPage(offset, search, ticketOptions),
          staleTime: 30_000,
        })
      : Promise.resolve({
          results: [],
          count: 0,
          hasMore: false,
          total: 0,
          linearStatuses: [] as string[],
          cycleOptions: [] as string[],
        }),
  ]);
  const {
    repositories,
    roots,
    integrations,
    session,
    agentSettings,
    reviewCheck,
  } = reference;
  const { checkouts, items, reservations, prs, recommendations, prReports } =
    workspace;
  const { cycles, events } = historyItemIds.length
    ? await cache.fetchQuery({
        queryKey: ["dashboard", "history", historyItemIds],
        queryFn: () => loadHistory(historyItemIds),
        staleTime: 30_000,
      })
    : { cycles: [], events: [] };

  const ticketIds = [
    ...new Set([
      ...items.flatMap((item) => [
        item.ticketId,
        ...item.additionalTickets.map((ticket) => ticket.id),
      ]),
    ]),
  ];
  const relatedTickets = ticketIds.length
    ? await unwrap(
        rpc.getTickets({
          ...h,
          fields: [
            "id",
            "identifier",
            "teamKey",
            "ticketNumber",
            "linearId",
            "title",
            "description",
            "url",
            "linearStatus",
            "cycle",
            "archived",
            "assignee",
            "linearCreatedAt",
            "syncedAt",
          ],
          filter: { id: { in: ticketIds } },
        }),
      )
    : [];
  const tickets = [
    ...new Map(
      [...ticketPage.results, ...relatedTickets].map((ticket) => [
        ticket.id,
        ticket,
      ]),
    ).values(),
  ];
  return {
    ticketPage,
    tickets,
    repositories,
    checkouts: checkouts.filter((checkout) => !checkout.removedAt),
    removedCheckouts: checkouts.filter((checkout) => !!checkout.removedAt),
    items,
    reservations,
    prs,
    prReports,
    cycles,
    events,
    roots,
    integrations,
    recommendations,
    session,
    agentSettings,
    reviewCheck,
  };
}
export type Dashboard = Awaited<ReturnType<typeof loadDashboard>>;
export type Ticket = Dashboard["tickets"][number];
export type WorkItem = Dashboard["items"][number];
export type PrReport = Dashboard["prReports"][number];
// A work item's or checkout's view of its PR's report. `id` is the subject's, so
// DOM ids stay unique; the URL fields say which PR the report describes.
export type ReviewSubject = Partial<Omit<PrReport, "id" | "url">> & {
  id: string;
  reviewCheckPrUrl?: string | null;
  prHealthPrUrl?: string | null;
};
export function reviewSubject(id: string, report?: PrReport): ReviewSubject {
  return {
    ...report,
    id,
    reviewCheckPrUrl: report?.url ?? null,
    prHealthPrUrl: report?.url ?? null,
  };
}
