export type TerminalVisit = {
  sessionId: string;
  kind: "agent" | "shell";
  checkoutId: string;
  checkoutName: string;
  path: string;
  name: string;
  ticket?: { identifier: string; url?: string | null };
  visitedAt: number;
};

const storageKey = "minions.terminal-history";
export const historyChanged = "minions:terminal-history";

// Visits saved before Directories were renamed Checkouts name the checkout
// directoryId and directoryName.
function fromBeforeCheckouts(entry: any) {
  if (!entry || typeof entry !== "object" || "checkoutId" in entry)
    return entry;
  const { directoryId, directoryName, ...rest } = entry;
  return { ...rest, checkoutId: directoryId, checkoutName: directoryName };
}

export function readTerminalHistory(): TerminalVisit[] {
  try {
    const entries: unknown = JSON.parse(
      localStorage.getItem(storageKey) || "[]",
    );
    if (!Array.isArray(entries)) return [];
    return entries
      .map(fromBeforeCheckouts)
      .filter(
        (entry): entry is TerminalVisit =>
          entry &&
          typeof entry.sessionId === "string" &&
          ["agent", "shell"].includes(entry.kind) &&
          typeof entry.checkoutId === "string" &&
          typeof entry.checkoutName === "string" &&
          typeof entry.path === "string" &&
          typeof entry.name === "string" &&
          Number.isFinite(entry.visitedAt) &&
          (!entry.ticket ||
            (typeof entry.ticket.identifier === "string" &&
              (entry.ticket.url == null ||
                typeof entry.ticket.url === "string"))),
      )
      .slice(0, 100);
  } catch {
    return [];
  }
}

export function addTerminalVisit(
  history: TerminalVisit[],
  visit: TerminalVisit,
) {
  return [
    visit,
    ...history.filter(
      (entry) =>
        entry.sessionId !== visit.sessionId || entry.kind !== visit.kind,
    ),
  ].slice(0, 100);
}

export function recordTerminalVisit(visit: Omit<TerminalVisit, "visitedAt">) {
  try {
    localStorage.setItem(
      storageKey,
      JSON.stringify(
        addTerminalVisit(readTerminalHistory(), {
          ...visit,
          visitedAt: Date.now(),
        }),
      ),
    );
    window.dispatchEvent(new Event(historyChanged));
  } catch {
    // Terminal access must still work when browser storage is unavailable.
  }
}

// The checkout's most recently visited session among the given open ones.
export function lastVisitedSession<
  T extends { sessionId: string; kind: string },
>(checkoutId: string, sessions: T[]): T | undefined {
  for (const visit of readTerminalHistory()) {
    if (visit.checkoutId !== checkoutId) continue;
    const session = sessions.find(
      (session) =>
        session.sessionId === visit.sessionId && session.kind === visit.kind,
    );
    if (session) return session;
  }
  return undefined;
}
