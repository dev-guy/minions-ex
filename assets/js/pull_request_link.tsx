import React from "react";
import { useQuery } from "@tanstack/react-query";
import { headers, loadWorkspace, rpc, unwrap } from "./api";
import { ExternalLink } from "./external_link";
import { LinkIcon } from "./link_icons";
import { RefreshIconButton } from "./refresh_icon_button";
import { refreshDirectory } from "./branch_name";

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
  return { title: directory?.prTitle || pr?.title, refresh };
}

// A GitHub pull request link with "#number: title" on hover, followed by a
// refresh button when the PR belongs to a directory or work item. With `icon`,
// the PR glyph leads the label inside the link.
export function PullRequestLink({
  href,
  title,
  icon = false,
  children,
}: {
  href?: string | null;
  title?: string | null;
  icon?: boolean;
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
    <TitledPullRequestLink href={href} title={title} icon={icon}>
      {children}
    </TitledPullRequestLink>
  );
}

function TitledPullRequestLink({
  href,
  title,
  icon,
  children,
}: {
  href: string;
  title?: string | null;
  icon: boolean;
  children: React.ReactNode;
}) {
  const cached = useCachedPullRequest(href);
  const prTitle = title || cached.title;
  const number = href.match(/\/pull\/(\d+)/)?.[1];
  const link = (
    <ExternalLink
      href={href}
      tooltip={prTitle && (number ? `#${number}: ${prTitle}` : prTitle)}
      copyLabel="Copy PR link"
      copyTooltip="Copy PR link"
    >
      {icon && <LinkIcon kind="pr" />}
      <span className="external-link-label">{children}</span>
    </ExternalLink>
  );
  if (!cached.refresh) return link;
  return (
    <span className="pull-request-link-actions">
      {link}
      <RefreshIconButton label="Refresh PR" refresh={cached.refresh} />
    </span>
  );
}
