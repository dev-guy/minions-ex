import React from "react";
import { CopyIconButton } from "./checkout_path";
import { githubBranchUrl, useRepositoryName } from "./github_links";
import { RefreshIconButton } from "./refresh_icon_button";
import { headers, rpc, unwrap } from "./api";

// Re-reads the checkout's branch from disk (and its PR from GitHub), for when
// it changed since the last scan.
export const refreshCheckout = (checkoutId: string) => () =>
  unwrap(rpc.refreshCheckout({ headers: headers(), input: { checkoutId } }));

// A checkout's Git branch as a monospace chip with copy-name and refresh
// buttons. When the repository is known, the chip links to the branch on
// GitHub in a new tab.
export function BranchName({
  branch,
  repositoryId,
  checkoutId,
}: {
  branch?: string | null;
  repositoryId?: string | null;
  checkoutId?: string | null;
}) {
  const repository = useRepositoryName(repositoryId);
  if (!repositoryId) return null;
  const refresh = checkoutId ? (
    <RefreshIconButton
      label="Refresh branch"
      refresh={refreshCheckout(checkoutId)}
    />
  ) : null;
  if (!branch)
    return (
      <span className="branch-name-actions">
        <code
          className="branch-name branch-name-detached"
          title={repository ? `${repository}: detached HEAD` : "Detached HEAD"}
        >
          detached
        </code>
        {refresh}
      </span>
    );
  const chip = (
    <code
      className="branch-name"
      data-tooltip={
        repository
          ? `Repository: ${repository}\nBranch: ${branch}`
          : `Branch: ${branch}`
      }
    >
      <span className="branch-name-text">{branch}</span>
    </code>
  );
  return (
    <span className="branch-name-actions">
      {repository ? (
        <>
          <a
            className="branch-link"
            href={githubBranchUrl(repository, branch)}
            target="_blank"
            rel="noreferrer"
            aria-label={`Open branch ${branch} on GitHub`}
          >
            {chip}
          </a>
          {/* Its own link, so hovering it says where it goes. */}
          <a
            className="external-link external-jump-link"
            href={githubBranchUrl(repository, branch)}
            target="_blank"
            rel="noreferrer"
            aria-label="Open in GitHub"
            data-tooltip="Open in GitHub"
          >
            <span aria-hidden="true">↗</span>
          </a>
        </>
      ) : (
        chip
      )}
      <CopyIconButton
        text={branch}
        label={`Copy branch name ${branch}`}
        tooltip="Copy branch name"
      />
      {refresh}
    </span>
  );
}
