import React from "react";
import { CopyIconButton } from "./directory_path";
import { githubBranchUrl, useRepositoryName } from "./github_links";

// A checkout's Git branch as a monospace chip with a copy-name button. When the
// repository is known, the chip links to the branch on GitHub in a new tab.
export function BranchName({
  branch,
  repositoryId,
}: {
  branch?: string | null;
  repositoryId?: string | null;
}) {
  const repository = useRepositoryName(repositoryId);
  if (!repositoryId) return null;
  if (!branch)
    return (
      <code
        className="branch-name branch-name-detached"
        title={repository ? `${repository}: detached HEAD` : "Detached HEAD"}
      >
        detached
      </code>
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
        <a
          className="branch-link"
          href={githubBranchUrl(repository, branch)}
          target="_blank"
          rel="noreferrer"
          aria-label={`Open branch ${branch} on GitHub`}
        >
          {chip} <span aria-hidden="true">↗</span>
        </a>
      ) : (
        chip
      )}
      <CopyIconButton
        text={branch}
        label={`Copy branch name ${branch}`}
        tooltip="Copy branch name"
      />
    </span>
  );
}
