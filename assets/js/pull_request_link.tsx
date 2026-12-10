import React from "react";
import { useQuery } from "@tanstack/react-query";
import { headers, loadWorkspace, rpc, unwrap } from "./api";
import { ExternalLink } from "./external_link";
import { LinkIcon } from "./link_icons";
import { RefreshIconButton } from "./refresh_icon_button";
import { refreshDirectory } from "./branch_name";
import { pullRequestRowPath } from "./routes";

// Reads the PR's title, and what to refresh it through (its directory, else
// its work item), from the cached workspace without fetching it.
function useCachedPullRequest(href: string) {
  const workspace = useQuery({
    queryKey: ["dashboard", "workspace"],
    queryFn: loadWorkspace,
    enabled: false,
  });
  const url = href.toLowerCase();
  const data = workspace.data;
  const directory = data?.directories.find(
    (d) => d.prUrl?.toLowerCase() === url,
  );
  const pr = data?.prs.find((p) => p.url.toLowerCase() === url);
  const workItemId = pr?.workItemId;
  // The directory whose Pull Requests row shows this PR: its own, else the one
  // its work item reserves.
  const rowDirectoryId =
    directory?.id ??
    data?.reservations.find((r) => r.workItemId === workItemId && !r.releasedAt)
      ?.directoryId;
  const refresh = directory?.available
    ? refreshDirectory(directory.id)
    : workItemId
      ? () =>
          unwrap(
            rpc.refreshWorkItemPullRequest({
              headers: headers(),
              input: { workItemId },
            }),
          )
      : undefined;
  return { title: directory?.prTitle || pr?.title, refresh, rowDirectoryId };
}

// A GitHub pull request link with "#number: title" on hover, followed by a
// refresh button when the PR belongs to a directory or work item. With `icon`,
// the PR glyph leads the label inside the link.
export function PullRequestLink({
  href,
  title,
  icon = false,
  refreshable = true,
  directoryId,
  to,
  children,
}: {
  href?: string | null;
  title?: string | null;
  icon?: boolean;
  // False leaves out the refresh button, e.g. in compact popups.
  refreshable?: boolean;
  // The checkout to refresh the PR through when the cached workspace doesn't
  // say how.
  directoryId?: string;
  // Where the PR number goes in the app; by default the PR's row in the Pull
  // Requests table. False links only to GitHub.
  to?: string | false;
  children: React.ReactNode;
}) {
  if (!href?.startsWith("https://"))
    return icon ? (
      <span className="icon-labeled">
        <LinkIcon kind="pr" />
        {children}
      </span>
    ) : (
      <span>{children}</span>
    );
  return (
    <TitledPullRequestLink
      href={href}
      title={title}
      icon={icon}
      refreshable={refreshable}
      directoryId={directoryId}
      to={to}
    >
      {children}
    </TitledPullRequestLink>
  );
}

function TitledPullRequestLink({
  href,
  title,
  icon,
  refreshable,
  directoryId,
  to,
  children,
}: {
  href: string;
  title?: string | null;
  icon: boolean;
  refreshable: boolean;
  directoryId?: string;
  to?: string | false;
  children: React.ReactNode;
}) {
  const cached = useCachedPullRequest(href);
  const prTitle = title || cached.title;
  const number = href.match(/\/pull\/(\d+)/)?.[1];
  const link = (
    <ExternalLink
      href={href}
      appHref={
        to === false
          ? undefined
          : to ||
            (cached.rowDirectoryId
              ? pullRequestRowPath(cached.rowDirectoryId)
              : undefined)
      }
      jumpLabel="Open in GitHub"
      tooltip={prTitle && (number ? `#${number}: ${prTitle}` : prTitle)}
      copyLabel="Copy PR link"
      copyTooltip="Copy PR link"
    >
      {icon && <LinkIcon kind="pr" />}
      <span className="external-link-label">{children}</span>
    </ExternalLink>
  );
  const refresh =
    cached.refresh ?? (directoryId ? refreshDirectory(directoryId) : undefined);
  if (!refreshable || !refresh) return link;
  return (
    <span className="pull-request-link-actions">
      {link}
      <RefreshIconButton label="Refresh PR" refresh={refresh} />
    </span>
  );
}
