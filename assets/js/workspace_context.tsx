import React from "react";
import { PullRequestLink } from "./pull_request_link";
import { BranchName, refreshDirectory } from "./branch_name";
import { RefreshIconButton } from "./refresh_icon_button";
import { DirectoryPath } from "./directory_path";
import { TicketLink, type TicketLinkTicket } from "./ticket_link";
import { IconLabeled } from "./link_icons";

export type WorkspaceContext = {
  directory?: {
    // Enables the branch's refresh button.
    id?: string;
    title?: string | null;
    path: string;
    branch?: string | null;
    repositoryId?: string | null;
  };
  ticket?: TicketLinkTicket;
  prUrl?: string | null;
  showPath?: boolean;
  // False leaves out the branch and PR refresh buttons.
  refreshable?: boolean;
  // Makes the directory name a link, e.g. to its Workspace row.
  directoryLink?: React.ComponentProps<typeof DirectoryPath>["link"];
  leading?: React.ReactNode;
  trailing?: React.ReactNode;
};

export function WorkspaceContextHeader({
  directory,
  ticket,
  prUrl,
  showPath = true,
  refreshable = true,
  directoryLink,
  leading,
  trailing,
}: WorkspaceContext) {
  const prNumber = prUrl?.match(/\/pull\/(\d+)(?:[/?#]|$)/)?.[1];
  return (
    <div className="stack-tight">
      <div className="actions workspace-context-links">
        {leading}
        {directory && (
          <DirectoryPath
            path={directory.path}
            title={directory.title}
            link={directoryLink}
          />
        )}
        <IconLabeled kind="ticket">
          {ticket ? (
            <TicketLink ticket={ticket} />
          ) : (
            <span className="muted">No ticket</span>
          )}
        </IconLabeled>
        {directory?.repositoryId && (
          <IconLabeled kind="branch">
            <BranchName
              branch={directory.branch}
              repositoryId={directory.repositoryId}
              directoryId={refreshable ? directory.id : undefined}
            />
          </IconLabeled>
        )}
        <span className="workspace-context-pr">
          {prUrl ? (
            <PullRequestLink
              href={prUrl}
              icon
              refreshable={refreshable}
              directoryId={directory?.id}
            >
              {prNumber ? `#${prNumber}` : "PR"}
            </PullRequestLink>
          ) : (
            <span className="pull-request-link-actions">
              <IconLabeled kind="pr">
                <span className="muted">No PR</span>
              </IconLabeled>
              {/* Finds a PR opened since the last scan. */}
              {refreshable && directory?.id && directory.repositoryId && (
                <RefreshIconButton
                  label="Refresh PR"
                  refresh={refreshDirectory(directory.id)}
                />
              )}
            </span>
          )}
        </span>
        {trailing}
      </div>
      {directory && showPath && (
        <code className="agent-directory-path">{directory.path}</code>
      )}
    </div>
  );
}
