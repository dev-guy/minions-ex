import {
  workspaceSessionsKey,
  type WorkspaceSessions,
} from "./workspace_sessions";
import { useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

type TerminalSession = {
  session_id: string;
  name: string;
  status: string;
  closed: boolean;
  tmux_name: string;
  tmux_socket: string;
};
// Opens a shell with a server-generated name and adds it to the session cache.
export function useOpenShell(checkoutId: string) {
  const cache = useQueryClient();
  return async () => {
    const terminal = (await unwrap(
      rpc.agentAction({
        headers: headers(),
        input: {
          operation: "open_terminal",
          params: { checkout_id: checkoutId },
        },
      }),
    )) as TerminalSession;
    cache.setQueryData<WorkspaceSessions>(
      workspaceSessionsKey,
      (data) =>
        data && {
          ...data,
          terminals: [
            ...data.terminals,
            { ...terminal, checkout_id: checkoutId },
          ],
        },
    );
    void cache.invalidateQueries({ queryKey: workspaceSessionsKey });
    return terminal;
  };
}
