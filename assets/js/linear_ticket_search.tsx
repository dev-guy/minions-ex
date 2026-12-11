import { useEffect, useState, type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

export type LinearTicketNode = {
  id: string;
  identifier: string;
  title: string;
  url: string | null;
  trackedTicketId: string | null;
  // Archived in minions; Linear doesn't know about it.
  trackedArchived: boolean;
};

// The ticket ID, opening the ticket in Linear in a new tab.
export function LinearTicketLink({ node }: { node: LinearTicketNode }) {
  if (!node.url) return <>{node.identifier}</>;
  return (
    <a
      className="external-link"
      href={node.url}
      target="_blank"
      rel="noreferrer"
      aria-label={`Open ${node.identifier} in Linear`}
      data-tooltip="Open in Linear"
    >
      {node.identifier} <span aria-hidden="true">↗</span>
    </a>
  );
}

type LinearTicketPage = {
  source: "cache" | "linear";
  nodes: LinearTicketNode[];
  pageInfo: { hasNextPage: boolean; endCursor: string | null };
};

// A debounced, paged search of tracked tickets and Linear. "auto" shows
// tracked tickets when any match and asks Linear otherwise; "linear" always
// asks Linear. `cycleIds` limits results to those Linear cycles.
export function useLinearTicketSearch({
  initial = "",
  source = "auto",
  cycleIds = [],
}: {
  initial?: string;
  source?: "auto" | "linear";
  cycleIds?: string[];
} = {}) {
  const [search, setSearch] = useState(initial);
  const [term, setTerm] = useState(initial);
  const [cursors, setCursors] = useState<(string | undefined)[]>([undefined]);
  useEffect(() => {
    const timer = window.setTimeout(() => setTerm(search.trim()), 400);
    return () => window.clearTimeout(timer);
  }, [search]);
  const query = useQuery({
    queryKey: ["linear-ticket-search", source, cycleIds, term, cursors.at(-1)],
    queryFn: () =>
      unwrap(
        rpc.searchLinear({
          headers: headers(),
          input: { term, afterCursor: cursors.at(-1), source, cycleIds },
        }),
      ) as Promise<LinearTicketPage>,
    enabled: !!term && term === search.trim(),
    retry: false,
    refetchOnWindowFocus: false,
  });
  return {
    search,
    query,
    page: cursors.length,
    searching: search.trim() !== term || query.isFetching,
    setSearch: (value: string) => {
      setSearch(value);
      setCursors([undefined]);
    },
    clear: () => {
      setSearch("");
      setTerm("");
      setCursors([undefined]);
    },
    previous: () => setCursors((current) => current.slice(0, -1)),
    next: () => {
      const cursor = query.data?.pageInfo.endCursor;
      if (cursor) setCursors((current) => [...current, cursor]);
    },
  };
}

export type LinearTicketSearchState = ReturnType<typeof useLinearTicketSearch>;

// The search box, its status and paging. `children` renders a page of results;
// `onChange` runs when the search or page changes, e.g. to clear a selection.
// `controls` sit beside the box, such as filters.
export function LinearTicketSearch({
  state,
  id,
  label = "Find a ticket",
  hint = "Enter a ticket ID or keywords to search cached tickets and Linear.",
  emptyText = "No tickets match in the cache or Linear.",
  disabled = false,
  onChange,
  controls,
  children,
}: {
  state: LinearTicketSearchState;
  id: string;
  label?: string;
  hint?: ReactNode;
  emptyText?: string;
  disabled?: boolean;
  onChange?: () => void;
  controls?: ReactNode;
  children: (page: LinearTicketPage) => ReactNode;
}) {
  const { search, query, searching, page } = state;
  const data = query.data;
  return (
    <>
      <label>
        {label}
        <input
          id={id}
          value={search}
          disabled={disabled}
          autoComplete="off"
          maxLength={200}
          onChange={(event) => {
            state.setSearch(event.target.value);
            onChange?.();
          }}
          placeholder="Ticket ID or keywords"
        />
      </label>
      {controls}
      {!search.trim() ? (
        hint && <p className="muted">{hint}</p>
      ) : searching ? (
        <p role="status">Searching tickets…</p>
      ) : query.error ? (
        <p role="alert">
          {query.error.message}{" "}
          <button type="button" onClick={() => void query.refetch()}>
            Retry
          </button>
        </p>
      ) : data ? (
        <>
          {children(data)}
          {!data.nodes.length && <p>{emptyText}</p>}
          <div className="actions">
            <button
              type="button"
              className="secondary"
              disabled={disabled || page === 1}
              onClick={() => {
                state.previous();
                onChange?.();
              }}
            >
              Previous
            </button>
            <span>Page {page}</span>
            <button
              type="button"
              className="secondary"
              disabled={
                disabled ||
                !data.pageInfo.hasNextPage ||
                !data.pageInfo.endCursor
              }
              onClick={() => {
                state.next();
                onChange?.();
              }}
            >
              Next
            </button>
          </div>
        </>
      ) : null}
    </>
  );
}
