import React from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { IconButton } from "./icon_button";

// A plain refresh icon that runs `refresh`, spins while it works, shows a
// failure in its tooltip, and reloads the dashboard when it settles.
export function RefreshIconButton({
  label,
  refresh,
}: {
  label: string;
  refresh: () => Promise<unknown>;
}) {
  const cache = useQueryClient();
  const run = useMutation({
    mutationFn: refresh,
    onSettled: () => cache.invalidateQueries({ queryKey: ["dashboard"] }),
  });
  return (
    <IconButton
      icon="hero-arrow-path"
      label={label}
      tooltip={
        run.error
          ? `Refresh failed: ${run.error.message}`
          : run.isPending
            ? "Refreshing…"
            : label
      }
      plain
      busy={run.isPending}
      disabled={run.isPending}
      onClick={() => run.mutate()}
    />
  );
}
