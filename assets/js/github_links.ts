import { useQuery } from "@tanstack/react-query";
import { loadDashboardReference } from "./api";

// Repository names are GitHub "owner/name" slugs (see LocalGit.Discovery).
export function githubRepositoryUrl(name: string) {
  return `https://github.com/${name}`;
}

export function githubBranchUrl(repository: string, branch: string) {
  const path = branch.split("/").map(encodeURIComponent).join("/");
  return `${githubRepositoryUrl(repository)}/tree/${path}`;
}

// Reads the repository's name from the cached reference data without fetching it.
export function useRepositoryName(repositoryId?: string | null) {
  const reference = useQuery({
    queryKey: ["dashboard", "reference"],
    queryFn: loadDashboardReference,
    enabled: false,
  });
  return reference.data?.repositories.find((r) => r.id === repositoryId)?.name;
}
