import { useQuery } from "@tanstack/react-query";
import { rpc, headers, unwrap } from "./api";
import { harnessLabel } from "./harness_label";

export { harnessLabel };

export type HarnessCapabilities = {
  inline: boolean;
  retry: boolean;
  skills: boolean;
  prAssessment: boolean;
  inbox: boolean;
};

// An agent CLI minions can start. `key` is what runs store; `executable` is the command.
export type Harness = {
  id: string;
  key: string;
  label: string;
  adapter: string;
  executable: string;
  enabled: boolean;
  position: number;
  defaultModel: string | null;
  defaultEffort: string;
  efforts: string[];
  skillPrefix: string;
  color: string;
  // Typed into the CLI to show its plan's limits, such as /usage.
  usageCommand: string;
  installed: boolean;
  capabilities: HarnessCapabilities;
  models: { id: string; name: string }[];
};

export const harnessesKey = ["harnesses"];

export async function listHarnesses(): Promise<Harness[]> {
  return unwrap(
    rpc.listHarnesses({
      headers: headers(),
      fields: [
        "id",
        "key",
        "label",
        "adapter",
        "executable",
        "enabled",
        "position",
        "defaultModel",
        "defaultEffort",
        "efforts",
        "skillPrefix",
        "color",
        "usageCommand",
        "installed",
        {
          capabilities: ["inline", "retry", "skills", "prAssessment", "inbox"],
        },
        { models: ["id", "name"] },
      ],
    }),
  );
}

// Rows change only from Settings, whose mutations invalidate this query.
export function useHarnesses() {
  return useQuery({
    queryKey: harnessesKey,
    queryFn: listHarnesses,
    staleTime: Infinity,
  });
}

// The last usage each harness showed. Checks run in the background, so this
// refetches on its own, unlike the harness rows.
export type HarnessUsage = {
  id: string;
  usage: string | null;
  usageCheckedAt: string | null;
  usageError: string | null;
};
const USAGE_FIELDS = ["id", "usage", "usageCheckedAt", "usageError"] as const;
export const harnessUsageKey = ["harness-usage"];

export function useHarnessUsage() {
  return useQuery({
    queryKey: harnessUsageKey,
    queryFn: async () =>
      (await unwrap(
        rpc.listHarnesses({ headers: headers(), fields: [...USAGE_FIELDS] }),
      )) as HarnessUsage[],
    refetchInterval: 60_000,
    refetchIntervalInBackground: false,
    refetchOnWindowFocus: "always",
  });
}

export async function checkHarnessUsage(id: string) {
  return (await unwrap(
    rpc.checkHarnessUsage({
      headers: headers(),
      identity: id,
      fields: [...USAGE_FIELDS],
    }),
  )) as HarnessUsage;
}

export function useHarnessLabel() {
  const harnesses = useHarnesses();
  return (key: string) => harnessLabel(harnesses.data, key);
}
