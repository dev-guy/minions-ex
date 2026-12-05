import React, { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

type Account = { login: string; active: boolean };
type Target = { repositoryId: string } | { workItemId: string };

export function useGithubAccounts() {
  return useQuery({
    queryKey: ["github-accounts"],
    queryFn: async () =>
      (
        (await unwrap(rpc.githubAccounts({ headers: headers() }))) as {
          accounts: Account[];
        }
      ).accounts,
    staleTime: 5 * 60_000,
  });
}

// Chooses the gh account that acts for a repository or work item. Blank falls back:
// a work item to its repository's account, a repository to gh's active account.
export function GithubIdentitySelect({
  id,
  label,
  target,
  value,
  fallback,
}: {
  id: string;
  label: string;
  target: Target;
  value: string | null | undefined;
  fallback: string;
}) {
  const accounts = useGithubAccounts();
  const cache = useQueryClient();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const logins = accounts.data?.map((account) => account.login) ?? [];
  // Keep a saved login visible even if gh has since logged it out.
  if (value && !logins.includes(value)) logins.push(value);

  return (
    <label className="github-identity" htmlFor={id}>
      {label}
      <select
        id={id}
        value={value ?? ""}
        disabled={saving || accounts.isPending}
        aria-busy={saving}
        onChange={async (event) => {
          setSaving(true);
          setError("");
          try {
            await unwrap(
              rpc.setGithubIdentity({
                headers: headers(),
                input: { ...target, githubLogin: event.target.value || null },
              }),
            );
            await cache.invalidateQueries({ queryKey: ["dashboard"] });
          } catch (e) {
            setError(e instanceof Error ? e.message : "Could not save");
          } finally {
            setSaving(false);
          }
        }}
      >
        <option value="">{fallback}</option>
        {logins.map((login) => (
          <option key={login} value={login}>
            {login}
          </option>
        ))}
      </select>
      {accounts.isError && (
        <span className="error">Could not read gh accounts.</span>
      )}
      {error && (
        <span role="alert" className="error">
          {error}
        </span>
      )}
    </label>
  );
}

export function RepositoryIdentities({
  repositories,
}: {
  repositories: { id: string; name: string; githubLogin?: string | null }[];
}) {
  const accounts = useGithubAccounts();
  const active = accounts.data?.find((account) => account.active)?.login;
  if (!repositories.length) return null;

  return (
    <div className="repository-identities">
      <h3>Repository identities</h3>
      <p className="muted">
        The gh account that acts for each repository's work items, directories
        and agents. A work item can choose its own.
      </p>
      {[...repositories]
        .sort((a, b) => a.name.localeCompare(b.name))
        .map((repository) => (
          <GithubIdentitySelect
            key={repository.id}
            id={`repository-identity-${repository.id}`}
            label={repository.name}
            target={{ repositoryId: repository.id }}
            value={repository.githubLogin}
            fallback={`gh's active account${active ? ` (${active})` : ""}`}
          />
        ))}
    </div>
  );
}
