import React from "react";
import { PullRequestLink } from "./pull_request_link";
import { BranchName, refreshCheckout } from "./branch_name";
import { RefreshIconButton } from "./refresh_icon_button";
import { CheckoutPath } from "./checkout_path";
import { TicketLink, type TicketLinkTicket } from "./ticket_link";
import { IconLabeled } from "./link_icons";

export type WorkspaceContext = {
  checkout?: {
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
  // Makes the checkout name a link, e.g. to its Workspace row.
  checkoutLink?: React.ComponentProps<typeof CheckoutPath>["link"];
  leading?: React.ReactNode;
  trailing?: React.ReactNode;
};

export function WorkspaceContextHeader({
  checkout,
  ticket,
  prUrl,
  showPath = true,
  refreshable = true,
  checkoutLink,
  leading,
  trailing,
}: WorkspaceContext) {
  const prNumber = prUrl?.match(/\/pull\/(\d+)(?:[/?#]|$)/)?.[1];
  return (
    <div className="stack-tight">
      <div className="actions workspace-context-links">
        {leading}
        {checkout && (
          <CheckoutPath
            path={checkout.path}
            title={checkout.title}
            link={checkoutLink}
          />
        )}
        <IconLabeled kind="ticket">
          {ticket ? (
            <TicketLink ticket={ticket} />
          ) : (
            <span className="muted">No ticket</span>
          )}
        </IconLabeled>
        {checkout?.repositoryId && (
          <IconLabeled kind="branch">
            <BranchName
              branch={checkout.branch}
              repositoryId={checkout.repositoryId}
              checkoutId={refreshable ? checkout.id : undefined}
            />
          </IconLabeled>
        )}
        <span className="workspace-context-pr">
          {prUrl ? (
            <PullRequestLink
              href={prUrl}
              icon
              refreshable={refreshable}
              checkoutId={checkout?.id}
            >
              {prNumber ? `#${prNumber}` : "PR"}
            </PullRequestLink>
          ) : (
            <span className="pull-request-link-actions">
              <IconLabeled kind="pr">
                <span className="muted">No PR</span>
              </IconLabeled>
              {/* Finds a PR opened since the last scan. */}
              {refreshable && checkout?.id && checkout.repositoryId && (
                <RefreshIconButton
                  label="Refresh PR"
                  refresh={refreshCheckout(checkout.id)}
                />
              )}
            </span>
          )}
        </span>
        {trailing}
      </div>
      {checkout && showPath && (
        <code className="agent-checkout-path">{checkout.path}</code>
      )}
    </div>
  );
}
