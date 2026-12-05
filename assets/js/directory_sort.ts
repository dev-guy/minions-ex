export type SortKey =
  | "priority"
  | "directory"
  | "root"
  | "repository"
  | "ticket"
  | "approvals"
  | "branch"
  | "gitStatus"
  | "status";
export type DirectorySort = ColumnSort<SortKey>;
export type DirectorySortValues = {
  priority: number | null;
  approvals: number | null;
  // Clean, local commits, uncommitted changes, then both; null without Git status.
  gitStatus: number | null;
  branch: string | null;
  // Position in the workflow, New first.
  status: number | null;
  reserved: boolean;
  directory: string;
  root: string | null;
  repository: string | null;
  ticket: TicketSortKey | null;
  path: string;
};

// A ticket ID sorts by team key, then by number: PROJ-999 before PROJ-1003.
export type TicketSortKey = readonly (string | number)[];
export type SortValue = string | number | boolean | TicketSortKey | null;

export function ticketSortKey(ticket: {
  identifier: string;
  teamKey?: string | null;
  ticketNumber?: number | null;
}): TicketSortKey {
  if (ticket.teamKey != null && ticket.ticketNumber != null)
    return [ticket.teamKey, ticket.ticketNumber];
  // Tickets without the stored parts (session snapshots) split their ID the
  // same way the server does.
  const match = /^(.+)-(\d+)$/.exec(ticket.identifier);
  return match ? [match[1], Number(match[2])] : [ticket.identifier];
}

export type ColumnSort<K extends string> = { key: K; descending: boolean };

export function toggleDirectorySort<K extends string>(
  sorts: ColumnSort<K>[],
  key: K,
  multiple: boolean,
): ColumnSort<K>[] {
  const current = sorts.find((sort) => sort.key === key);
  if (!multiple)
    return [{ key, descending: current ? !current.descending : false }];
  if (!current) return [...sorts, { key, descending: false }];
  if (current.descending) return sorts.filter((sort) => sort.key !== key);
  return sorts.map((sort) =>
    sort.key === key ? { ...sort, descending: true } : sort,
  );
}

export function compareDirectories(
  left: DirectorySortValues,
  right: DirectorySortValues,
  sorts: DirectorySort[],
): number {
  // Keep active work visible above unused checkouts.
  if (left.reserved !== right.reserved) return left.reserved ? -1 : 1;
  return (
    compareColumns(left, right, sorts) ||
    left.path.localeCompare(right.path, undefined, { numeric: true })
  );
}

// Compares rows by each sort in turn; 0 when every sorted column ties.
export function compareColumns<K extends string>(
  left: Record<K, SortValue>,
  right: Record<K, SortValue>,
  sorts: ColumnSort<K>[],
): number {
  for (const sort of sorts) {
    const a = left[sort.key],
      b = right[sort.key];
    // Missing values stay last in either direction.
    if (a == null && b != null) return 1;
    if (a != null && b == null) return -1;
    if (a == null || b == null) continue;
    const difference = compareValues(a, b);
    if (difference) return sort.descending ? -difference : difference;
  }
  return 0;
}

// Keys compare part by part; a shorter key that matches so far comes first.
function compareValues(
  a: Exclude<SortValue, null>,
  b: Exclude<SortValue, null>,
): number {
  if (Array.isArray(a) && Array.isArray(b)) {
    for (let index = 0; index < Math.min(a.length, b.length); index++) {
      const difference = compareValues(a[index], b[index]);
      if (difference) return difference;
    }
    return a.length - b.length;
  }
  return typeof a === "number" && typeof b === "number"
    ? a - b
    : String(a).localeCompare(String(b), undefined, {
        numeric: true,
        sensitivity: "base",
      });
}
