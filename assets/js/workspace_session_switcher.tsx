import { useSessionSnapshot } from "./workspace_sessions";
import { harnessLabel, useHarnesses, type Harness } from "./harnesses";

export type WorkspaceSession = {
  sessionId: string;
  kind: "agent" | "shell";
  // An agent session's harness key.
  harness?: string;
  name: string;
  status: string;
  color?: string | null;
  ticket?: { identifier: string; url?: string | null };
  prUrl?: string | null;
};

// A plain run is named after its harness; its skill is "plain". Skill runs
// carry their label; runs started before skills were definitions fall back to the
// skill command.
export const agentSessionName = (
  run: { skill: string; agent: string; inputs: { label?: string } },
  harnesses: Harness[] | undefined,
) =>
  run.skill === "plain"
    ? harnessLabel(harnesses, run.agent)
    : run.inputs.label || run.skill;
export function useWorkspaceSessions(directoryId: string) {
  const snapshot = useSessionSnapshot();
  const harnesses = useHarnesses().data;
  const terminals = (snapshot.data?.terminals || []).filter(
    (terminal) => terminal.directory_id === directoryId,
  );
  const sessions: WorkspaceSession[] = [
    ...(snapshot.data?.runs || [])
      .filter((run) => run.directory_id === directoryId && !run.closed)
      .map((run) => ({
        sessionId: run.session_id,
        kind: "agent" as const,
        harness: run.agent,
        name: run.name || agentSessionName(run, harnesses),
        status: run.status,
        color: run.color,
        ticket: run.ticket || undefined,
        prUrl: run.inputs.pr_url,
      })),
    ...terminals
      .filter((shell) => !shell.closed)
      .map((shell) => ({
        sessionId: shell.session_id,
        kind: "shell" as const,
        name: shell.name,
        status: shell.status,
        color: shell.color,
      })),
  ];
  return {
    sessions,
    terminals,
    query: snapshot,
    loading: snapshot.isPending,
    error: snapshot.isError,
  };
}
export const sessionKey = (session: WorkspaceSession) =>
  `${session.kind}:${session.sessionId}`;
