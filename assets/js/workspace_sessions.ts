import { useQuery, queryOptions } from "@tanstack/react-query";
import { rpc, headers, unwrap } from "./api";
import type { Run } from "./agent_actions";

export type Shell = {
  session_id: string;
  directory_id: string;
  name: string;
  status: string;
  color?: string | null;
  closed: boolean;
  tmux_name: string;
  tmux_socket: string;
};
export type WorkspaceSessions = {
  runs: Run[];
  occupied_directories: string[];
  terminals: Shell[];
};
export const workspaceSessionsKey = ["workspace-sessions"];
export function hasActiveSessions(data?: WorkspaceSessions) {
  return (
    !!data &&
    (data.runs.some(
      (run) =>
        !run.closed &&
        ["starting", "resetting", "running"].includes(run.status),
    ) ||
      data.terminals.some(
        (terminal) =>
          !terminal.closed && ["starting", "running"].includes(terminal.status),
      ))
  );
}
// App owns the polling timer. Row components only subscribe to this shared cache.
export function sessionSnapshotOptions(poll = false, enabled = true) {
  return queryOptions({
    queryKey: workspaceSessionsKey,
    queryFn: async () =>
      (await unwrap(
        rpc.agentAction({
          headers: headers(),
          input: { operation: "workspace_sessions", params: {} },
        }),
      )) as WorkspaceSessions,
    enabled,
    staleTime: 30_000,
    refetchOnWindowFocus: poll ? "always" : false,
    refetchIntervalInBackground: false,
    refetchInterval: poll
      ? (query) => (hasActiveSessions(query.state.data) ? 5_000 : 60_000)
      : false,
  });
}

export function useSessionSnapshot(poll = false, enabled = true) {
  return useQuery(sessionSnapshotOptions(poll, enabled));
}
