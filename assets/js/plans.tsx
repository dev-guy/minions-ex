import { useEffect, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import {
  LinearTicketSearch,
  LinearTicketLink,
  useLinearTicketSearch,
  type LinearTicketNode,
} from "./linear_ticket_search";
import { followLink, routePath, ticketRowPath, type PlansTab } from "./routes";

type Ticket = {
  id: string;
  identifier: string;
  title: string;
  url: string | null;
};
type Entry = {
  ticketId: string;
  dependsOn: string[];
  identifier: string | null;
  title: string | null;
  url: string | null;
};

const plansKey = ["plans"] as const;
const planKey = (id: string) => ["plans", id] as const;
const MAX_ENTRIES = 100;

const REASONS: Record<string, string> = {
  ticket_missing: "Ticket no longer tracked",
  ticket_archived: "Ticket archived",
  dependency_unverified: "Waiting for prerequisite production confirmation",
  choose_checkout: "Choose a checkout",
  production_unverified: "Merged; production deployment not confirmed",
  work_item_ready: "Next step available",
  human_approval: "Waiting for human approval",
  review_pending: "Reviews pending",
  qa_pending: "QA pending",
  work_item_in_progress: "Waiting on existing work",
  work_done: "All work items are Done",
};
const readable = (value: string) => value.replaceAll("_", " ");
const label = (entries: Entry[], id: string) =>
  entries.find((entry) => entry.ticketId === id)?.identifier ??
  "Untracked ticket";

function usePlans() {
  return useQuery({
    queryKey: plansKey,
    queryFn: () =>
      unwrap(rpc.listPlans({ headers: headers(), fields: ["id", "name"] })),
  });
}

function usePlan(id: string) {
  return useQuery({
    queryKey: planKey(id),
    queryFn: () =>
      unwrap(
        rpc.getPlan({
          headers: headers(),
          getBy: { id },
          fields: [
            "id",
            "name",
            "cycles",
            "version",
            {
              queue: [
                "ticketId",
                "dependsOn",
                "state",
                "reason",
                "identifier",
                "title",
                "url",
                {
                  workItems: [
                    "id",
                    "repository",
                    "branch",
                    "status",
                    "nextStep",
                    "checkoutId",
                  ],
                },
              ],
            },
            { unplanned: ["id", "identifier", "title", "url"] },
          ],
        }),
      ),
    enabled: Boolean(id),
    refetchInterval: 15_000,
  });
}

// "CORE · Cycle 42": each team numbers its own cycles, so a plan names a
// cycle with its team. A name without a team matches every team's cycle.
const SEPARATOR = " · ";
const MAX_CYCLES = 20;

// Every Linear cycle, labelled "TEAM · name".
function useLinearCycles() {
  return useQuery({
    queryKey: ["linear-cycles"],
    queryFn: async () =>
      (
        (await unwrap(
          rpc.linearSearchOptions({
            headers: headers(),
            input: { kind: "cycle", teamPrefixes: [] },
          }),
        )) as { options: { id: string; label: string }[] }
      ).options,
    staleTime: 300_000,
    retry: false,
  });
}

// Linear's cycles plus those of tracked tickets, so cycles still show when
// Linear can't be reached.
function useCycleOptions() {
  const linear = useLinearCycles();
  const tracked = useQuery({
    queryKey: ["ticketTeamCycleOptions"],
    queryFn: async () =>
      (
        await unwrap(
          rpc.ticketTeamCycleOptions({
            headers: headers(),
            fields: ["teamKey", "cycle"],
          }),
        )
      ).flatMap(({ teamKey, cycle }) =>
        cycle ? [teamKey ? `${teamKey}${SEPARATOR}${cycle}` : cycle] : [],
      ),
    staleTime: 60_000,
  });
  return [
    ...new Set([
      ...(linear.data ?? []).map((option) => option.label),
      ...(tracked.data ?? []),
    ]),
  ].sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
}

function CyclesInput({
  id,
  value,
  onChange,
  disabled,
}: {
  id: string;
  value: string[];
  onChange: (value: string[]) => void;
  disabled?: boolean;
}) {
  const options = useCycleOptions();
  const [draft, setDraft] = useState("");
  const cycle = draft.trim();
  const full = value.length >= MAX_CYCLES;
  const add = () => {
    if (!cycle || full) return;
    if (!value.includes(cycle)) onChange([...value, cycle]);
    setDraft("");
  };
  return (
    <div className="plan-cycles" id={id}>
      {value.length > 0 && (
        <ul className="plan-cycle-list" aria-label="Linear cycles">
          {value.map((item) => (
            <li key={item} className="plan-cycle">
              {item}
              <button
                type="button"
                className="plan-cycle-remove"
                aria-label={`Remove ${item}`}
                disabled={disabled}
                onClick={() =>
                  onChange(value.filter((other) => other !== item))
                }
              >
                <span aria-hidden="true">×</span>
              </button>
            </li>
          ))}
        </ul>
      )}
      <input
        id={`${id}-input`}
        list={`${id}-options`}
        aria-label="Add a Linear cycle"
        placeholder={full ? "Cycle limit reached" : "Team · Cycle (optional)"}
        autoComplete="off"
        maxLength={100}
        value={draft}
        disabled={disabled || full}
        onChange={(event) => setDraft(event.target.value)}
        onKeyDown={(event) => {
          if (event.key !== "Enter") return;
          event.preventDefault();
          add();
        }}
      />
      <datalist id={`${id}-options`}>
        {options
          .filter((option) => !value.includes(option))
          .map((option) => (
            <option key={option} value={option} />
          ))}
      </datalist>
      <button
        type="button"
        id={`${id}-add`}
        className="secondary small"
        disabled={disabled || full || !cycle}
        onClick={add}
      >
        Add cycle
      </button>
    </div>
  );
}

// Opens the ticket in Linear in a new tab.
function LinearJump({ url }: { url: string | null }) {
  return url ? (
    <a
      className="external-link external-jump-link"
      href={url}
      target="_blank"
      rel="noreferrer"
      aria-label="Open in Linear"
      data-tooltip="Open in Linear"
    >
      <span aria-hidden="true">↗</span>
    </a>
  ) : null;
}

// "Next step available" opens the work item's row in the Workspace table.
function PlanState({
  row,
}: {
  row: {
    state: string;
    reason: string;
    workItems: { nextStep: string | null; checkoutId: string | null }[];
  };
}) {
  const stateLabel =
    row.state === "ready" ? "Ready" : row.state === "done" ? "Done" : "Waiting";
  const text = `${stateLabel}: ${REASONS[row.reason] ?? readable(row.reason)}`;
  const checkoutId =
    row.reason === "work_item_ready"
      ? row.workItems.find((item) => item.nextStep && item.checkoutId)
          ?.checkoutId
      : null;
  const className = `plan-state plan-state-${row.state}`;
  return checkoutId ? (
    <a
      className={className}
      href={routePath({ view: "work", checkoutId })}
      onClick={followLink}
      title="Open in the Workspace table"
    >
      {text}
    </a>
  ) : (
    <span className={className}>{text}</span>
  );
}

function TicketName({ entry }: { entry: Entry }) {
  return entry.identifier ? (
    <span className="plan-ticket-name">
      <a href={ticketRowPath(entry.identifier)} onClick={followLink}>
        {entry.identifier}
      </a>
      <LinearJump url={entry.url} />: {entry.title}
    </span>
  ) : (
    <span className="plan-ticket-name muted">Untracked ticket</span>
  );
}

function NewPlanForm({
  onCreated,
  disabled,
}: {
  onCreated: (id: string) => void;
  disabled: boolean;
}) {
  const cache = useQueryClient();
  const [name, setName] = useState("");
  const [cycles, setCycles] = useState<string[]>([]);
  const create = useMutation({
    mutationFn: () =>
      unwrap(
        rpc.createPlan({
          headers: headers(),
          input: { name, cycles },
          fields: ["id"],
        }),
      ),
    onSuccess: async (plan) => {
      setName("");
      setCycles([]);
      // The list must hold the plan before the path names it.
      await cache.invalidateQueries({ queryKey: plansKey, exact: true });
      onCreated(plan.id);
    },
  });
  return (
    <form
      id="new-plan-form"
      className="plans-form"
      onSubmit={(event) => {
        event.preventDefault();
        if (!disabled && name.trim()) create.mutate();
      }}
    >
      <input
        id="new-plan-name"
        aria-label="New plan name"
        placeholder="New plan name"
        required
        pattern=".*\S.*"
        title="Enter a name for the plan."
        autoComplete="off"
        maxLength={100}
        value={name}
        disabled={disabled}
        onChange={(event) => setName(event.target.value)}
      />
      <CyclesInput
        id="new-plan-cycles"
        value={cycles}
        onChange={setCycles}
        disabled={disabled}
      />
      <button
        id="create-plan"
        className="secondary"
        disabled={disabled || create.isPending}
      >
        Create plan
      </button>
      {create.error && (
        <p role="alert" className="error">
          {create.error.message}
        </p>
      )}
    </form>
  );
}

function PlanCyclesForm({ id, cycles }: { id: string; cycles: string[] }) {
  const cache = useQueryClient();
  const [value, setValue] = useState(cycles);
  const save = useMutation({
    mutationFn: () =>
      unwrap(
        rpc.setPlanCycles({
          headers: headers(),
          identity: id,
          input: { cycles: value },
        }),
      ),
    onSuccess: () => cache.invalidateQueries({ queryKey: planKey(id) }),
  });
  const changed = value.join("\n") !== cycles.join("\n");
  return (
    <form
      id="plan-cycles-form"
      className="plans-form"
      onSubmit={(event) => {
        event.preventDefault();
        if (changed) save.mutate();
      }}
    >
      <CyclesInput
        id="plan-cycles"
        value={value}
        onChange={setValue}
        disabled={save.isPending}
      />
      <button
        id="save-plan-cycles"
        className="secondary"
        disabled={!changed || save.isPending}
      >
        Save cycles
      </button>
      {save.error && (
        <p role="alert" className="error">
          {save.error.message}
        </p>
      )}
    </form>
  );
}

const matchesCycle = (label: string, cycle: string) =>
  label === cycle ||
  (!cycle.includes(SEPARATOR) && label.endsWith(`${SEPARATOR}${cycle}`));

// Linear cycle IDs for the plan's cycles.
function useLinearCycleIds(cycles: string[]) {
  const linear = useLinearCycles();
  return (linear.data ?? [])
    .filter((option) =>
      cycles.some((cycle) => matchesCycle(option.label, cycle)),
    )
    .map((option) => option.id);
}

function TicketPicker({
  entries,
  cycles,
  onAdd,
}: {
  entries: Entry[];
  cycles: string[];
  onAdd: (ticket: Ticket) => void;
}) {
  const [inCycle, setInCycle] = useState(true);
  const cycleIds = useLinearCycleIds(cycles);
  const limited = inCycle && cycleIds.length > 0;
  const search = useLinearTicketSearch({
    source: "linear",
    cycleIds: limited ? cycleIds : [],
  });
  const add = useMutation({
    mutationFn: async (node: LinearTicketNode) => {
      if (node.trackedTicketId && node.trackedArchived)
        await unwrap(
          rpc.setTicketArchived({
            headers: headers(),
            identity: node.trackedTicketId,
            input: { archived: false },
          }),
        );
      const id =
        node.trackedTicketId ??
        (
          (await unwrap(
            rpc.trackLinearTicket({
              headers: headers(),
              input: { issueId: node.id },
            }),
          )) as { id: string }
        ).id;
      return {
        id,
        identifier: node.identifier,
        title: node.title,
        url: node.url,
      };
    },
    onSuccess: onAdd,
  });
  const full = entries.length >= MAX_ENTRIES;
  const planned = (node: LinearTicketNode) =>
    entries.some((entry) => entry.ticketId === node.trackedTicketId);
  return (
    <div className="plan-ticket-picker" id="plan-ticket-picker">
      <LinearTicketSearch
        state={search}
        id="plan-ticket-query"
        label="Find a Linear ticket"
        hint={null}
        emptyText="No Linear tickets matched."
        disabled={add.isPending}
        controls={
          cycleIds.length > 0 && (
            <label className="plan-in-cycle">
              <input
                id="plan-search-in-cycle"
                type="checkbox"
                checked={inCycle}
                onChange={(event) => setInCycle(event.target.checked)}
              />
              Only {cycles.length === 1 ? cycles[0] : "the plan's cycles"}
            </label>
          )
        }
      >
        {(page) => (
          <ul className="plan-ticket-results" id="plan-ticket-results">
            {page.nodes.map((node) => (
              <li key={node.id}>
                <span>
                  <LinearTicketLink node={node} />: {node.title}
                  {node.trackedArchived && !planned(node) && (
                    <span className="muted"> · Archived</span>
                  )}
                </span>
                <button
                  type="button"
                  className="secondary small"
                  id={`add-plan-ticket-${node.id}`}
                  aria-label={`Add ${node.identifier}`}
                  aria-busy={add.isPending && add.variables?.id === node.id}
                  disabled={full || add.isPending || planned(node)}
                  onClick={() => add.mutate(node)}
                >
                  {planned(node)
                    ? "Added"
                    : node.trackedArchived
                      ? "Unarchive and add"
                      : "Add"}
                </button>
              </li>
            ))}
          </ul>
        )}
      </LinearTicketSearch>
      {add.error && (
        <p role="alert" className="error">
          {add.error.message}
        </p>
      )}
      {full && (
        <p className="muted">A plan holds at most {MAX_ENTRIES} tickets.</p>
      )}
    </div>
  );
}

function PlanEditor({
  planId,
  cycles,
  version,
  initial,
  onDone,
}: {
  planId: string;
  cycles: string[];
  version: number;
  initial: Entry[];
  onDone: () => void;
}) {
  const cache = useQueryClient();
  const [entries, setEntries] = useState(initial);
  const save = useMutation({
    mutationFn: () =>
      unwrap(
        rpc.configurePlan({
          headers: headers(),
          identity: planId,
          input: {
            version,
            entries: entries.map(({ ticketId, dependsOn }) => ({
              ticketId,
              dependsOn,
            })),
          },
        }),
      ),
    onSuccess: async () => {
      await cache.invalidateQueries({ queryKey: planKey(planId) });
      onDone();
    },
  });
  const busy = save.isPending;
  const move = (from: number, to: number) =>
    setEntries((current) => {
      const copy = [...current];
      copy.splice(to, 0, ...copy.splice(from, 1));
      return copy;
    });
  const setDependsOn = (id: string, dependsOn: string[]) =>
    setEntries((current) =>
      current.map((entry) =>
        entry.ticketId === id ? { ...entry, dependsOn } : entry,
      ),
    );

  return (
    <div className="plan-editor" id="plan-editor">
      <TicketPicker
        entries={entries}
        cycles={cycles}
        onAdd={(ticket) =>
          setEntries((current) => [
            ...current,
            {
              ticketId: ticket.id,
              identifier: ticket.identifier,
              title: ticket.title,
              url: ticket.url,
              dependsOn: [],
            },
          ])
        }
      />
      {entries.length === 0 && (
        <p className="muted">No tickets selected for this plan.</p>
      )}
      <ol className="plan-entries">
        {entries.map((entry, index) => {
          const name = entry.identifier ?? "untracked ticket";
          const isPrerequisite = entries.some((other) =>
            other.dependsOn.includes(entry.ticketId),
          );
          const candidates = entries.filter(
            (other) =>
              other.ticketId !== entry.ticketId &&
              !entry.dependsOn.includes(other.ticketId),
          );
          return (
            <li
              key={entry.ticketId}
              className="plan-entry"
              id={`plan-entry-${entry.ticketId}`}
            >
              <div className="plan-entry-head">
                <TicketName entry={entry} />
                <span className="plan-entry-actions">
                  <button
                    type="button"
                    className="secondary small"
                    aria-label={`Move ${name} up`}
                    disabled={busy || index === 0}
                    onClick={() => move(index, index - 1)}
                  >
                    ↑
                  </button>
                  <button
                    type="button"
                    className="secondary small"
                    aria-label={`Move ${name} down`}
                    disabled={busy || index === entries.length - 1}
                    onClick={() => move(index, index + 1)}
                  >
                    ↓
                  </button>
                  <button
                    type="button"
                    className="secondary small"
                    aria-label={`Remove ${name}`}
                    title={
                      isPrerequisite
                        ? "Remove it as a prerequisite first"
                        : undefined
                    }
                    disabled={busy || isPrerequisite}
                    onClick={() =>
                      setEntries((current) =>
                        current.filter((e) => e.ticketId !== entry.ticketId),
                      )
                    }
                  >
                    Remove
                  </button>
                </span>
              </div>
              {(candidates.length > 0 || entry.dependsOn.length > 0) && (
                <div className="plan-entry-deps">
                  <span className="muted">Prerequisites:</span>
                  {entry.dependsOn.map((id) => (
                    <button
                      type="button"
                      key={id}
                      className="secondary small"
                      aria-label={`Remove prerequisite ${label(entries, id)} for ${name}`}
                      disabled={busy}
                      onClick={() =>
                        setDependsOn(
                          entry.ticketId,
                          entry.dependsOn.filter((dep) => dep !== id),
                        )
                      }
                    >
                      {label(entries, id)} ×
                    </button>
                  ))}
                  {candidates.length > 0 && (
                    <select
                      aria-label={`Add prerequisite for ${name}`}
                      value=""
                      disabled={busy}
                      onChange={(event) =>
                        setDependsOn(entry.ticketId, [
                          ...entry.dependsOn,
                          event.target.value,
                        ])
                      }
                    >
                      <option value="" disabled>
                        Add…
                      </option>
                      {candidates.map((other) => (
                        <option key={other.ticketId} value={other.ticketId}>
                          {label(entries, other.ticketId)}
                        </option>
                      ))}
                    </select>
                  )}
                </div>
              )}
            </li>
          );
        })}
      </ol>
      <p className="muted">
        Production deployments aren&apos;t tracked yet, so a ticket with
        prerequisites stays waiting.
      </p>
      {save.error && (
        <p role="alert" className="error">
          {save.error.message}
        </p>
      )}
      <div className="dialog-footer">
        <button
          type="button"
          className="secondary"
          id="cancel-plan-edit"
          disabled={busy}
          onClick={onDone}
        >
          Cancel
        </button>
        <button
          type="button"
          id="save-plan"
          disabled={busy}
          aria-busy={busy}
          onClick={() => save.mutate()}
        >
          {busy ? "Saving…" : "Save tickets"}
        </button>
      </div>
    </div>
  );
}

const PLAN_TABS: { id: PlansTab; label: string }[] = [
  { id: "queue", label: "Queue" },
  { id: "edit", label: "Edit tickets" },
];

function PlanTabs({
  tab,
  onTab,
}: {
  tab: PlansTab;
  onTab: (tab: PlansTab) => void;
}) {
  return (
    <div
      className="terminal-view-tabs settings-tabs plan-tabs"
      role="tablist"
      aria-label="Plan"
    >
      {PLAN_TABS.map(({ id, label }, index) => (
        <button
          key={id}
          id={`plan-${id}-tab`}
          type="button"
          role="tab"
          aria-selected={tab === id}
          aria-controls={`plan-${id}-panel`}
          tabIndex={tab === id ? 0 : -1}
          onClick={() => onTab(id)}
          onKeyDown={(event) => {
            if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key))
              return;
            event.preventDefault();
            const next =
              event.key === "Home"
                ? 0
                : event.key === "End"
                  ? PLAN_TABS.length - 1
                  : (index +
                      (event.key === "ArrowRight" ? 1 : -1) +
                      PLAN_TABS.length) %
                    PLAN_TABS.length;
            onTab(PLAN_TABS[next].id);
            document.getElementById(`plan-${PLAN_TABS[next].id}-tab`)?.focus();
          }}
        >
          {label}
        </button>
      ))}
    </div>
  );
}

export function PlansView({
  tab,
  planId,
  onRoute,
  summary,
}: {
  tab: PlansTab;
  // The plan the path names; without one, or naming no plan, the first plan.
  planId?: string;
  onRoute: (
    route: { tab: PlansTab; planId?: string },
    options?: { replace?: boolean },
  ) => void;
  summary?: ReactNode;
}) {
  const plans = usePlans();
  // Bumped when an edit is saved or cancelled, so the editor starts over.
  const [draft, setDraft] = useState(0);
  const editing = tab === "edit";
  const named = plans.data?.some((p) => p.id === planId);
  const selected =
    (plans.data ? (named ? planId : plans.data[0]?.id) : planId) ?? "";
  // The path always names the plan shown.
  useEffect(() => {
    if (plans.data && selected && selected !== planId)
      onRoute({ tab, planId: selected }, { replace: true });
  }, [plans.data, selected, planId, tab, onRoute]);
  const onTab = (next: PlansTab) => onRoute({ tab: next, planId: selected });
  const choose = (id: string) => onRoute({ tab, planId: id });
  const plan = usePlan(selected);
  const entries: Entry[] = plan.data?.queue ?? [];
  const unplanned = plan.data?.unplanned ?? [];
  const error = plans.error ?? plan.error;
  const finishEdit = () => {
    setDraft((current) => current + 1);
    onTab("queue");
  };

  return (
    <section className="panel plans" id="plans">
      {summary}
      <div className="plans-header">
        <select
          id="plan-select"
          aria-label="Plan"
          value={selected}
          // Switching plans would drop the ticket edit in progress.
          disabled={editing}
          onChange={(event) => choose(event.target.value)}
        >
          {!selected && <option value="">No plans yet</option>}
          {plans.data?.map((p) => (
            <option key={p.id} value={p.id}>
              {p.name}
            </option>
          ))}
        </select>
        {/* Creating a plan switches to it, which would drop an open edit. */}
        <NewPlanForm onCreated={choose} disabled={editing} />
      </div>
      {error && (
        <p role="alert" className="error">
          {error.message}
        </p>
      )}
      {(plans.isPending || (selected && plan.isPending)) && (
        <p role="status">Loading plan…</p>
      )}
      <PlanTabs tab={tab} onTab={onTab} />
      <div
        id="plan-edit-panel"
        role="tabpanel"
        aria-labelledby="plan-edit-tab"
        hidden={!editing}
      >
        {plan.data ? (
          <PlanEditor
            key={`${plan.data.id}:${plan.data.version}:${draft}`}
            planId={plan.data.id}
            cycles={plan.data.cycles}
            version={plan.data.version}
            initial={entries}
            onDone={finishEdit}
          />
        ) : (
          !plans.isPending && (
            <p className="muted">Create a plan to choose its tickets.</p>
          )
        )}
      </div>
      <div
        id="plan-queue-panel"
        role="tabpanel"
        aria-labelledby="plan-queue-tab"
        hidden={editing}
      >
        {plan.data && (
          <PlanCyclesForm
            key={`${plan.data.id}:${plan.data.cycles.join("\n")}`}
            id={plan.data.id}
            cycles={plan.data.cycles}
          />
        )}
        {plan.data && unplanned.length > 0 && (
          <details className="plan-unplanned" id="plan-unplanned">
            <summary>
              {unplanned.length} {unplanned.length === 1 ? "ticket" : "tickets"}{" "}
              in{" "}
              {plan.data.cycles.length === 1
                ? plan.data.cycles[0]
                : "the plan's cycles"}{" "}
              {unplanned.length === 1 ? "isn't" : "aren't"} in this plan
            </summary>
            <ul>
              {unplanned.map((ticket) => (
                <li key={ticket.id}>
                  <a
                    href={ticketRowPath(ticket.identifier)}
                    onClick={followLink}
                  >
                    {ticket.identifier}
                  </a>
                  <LinearJump url={ticket.url} />: {ticket.title}
                </li>
              ))}
            </ul>
          </details>
        )}
        {plan.data && (
          <ol className="plan-entries" id="plan-rows">
            {entries.length === 0 && (
              <li className="muted">No tickets selected for this plan.</li>
            )}
            {plan.data.queue?.map((row) => (
              <li
                key={row.ticketId}
                className="plan-entry"
                id={`plan-row-${row.ticketId}`}
              >
                <div className="plan-entry-head">
                  <TicketName entry={row} />
                  <PlanState row={row} />
                </div>
                {row.dependsOn.length > 0 && (
                  <p className="muted">
                    Prerequisites:{" "}
                    {row.dependsOn.map((id) => label(entries, id)).join(", ")}
                  </p>
                )}
                {row.workItems.length > 0 && (
                  <ul className="plan-work-items">
                    {row.workItems.map((item) => (
                      <li key={item.id}>
                        <strong>{item.repository}</strong>
                        {item.branch && <code>{item.branch}</code>}
                        <span>{readable(item.status)}</span>
                        {item.nextStep && (
                          <span className="muted">
                            next: {readable(item.nextStep)}
                          </span>
                        )}
                      </li>
                    ))}
                  </ul>
                )}
              </li>
            ))}
          </ol>
        )}
      </div>
    </section>
  );
}
