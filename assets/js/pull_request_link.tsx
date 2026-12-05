import React from "react";
import { useQuery } from "@tanstack/react-query";
import { loadWorkspace } from "./api";
import { ExternalLink } from "./external_link";
import { LinkIcon } from "./link_icons";

// Reads titles from the cached workspace without fetching it.
function usePullRequestTitle(href: string) {
  const workspace = useQuery({
    queryKey: ["dashboard", "workspace"],
    queryFn: loadWorkspace,
    enabled: false,
  });
  const url = href.toLowerCase();
  const data = workspace.data;
  return (
    data?.directories.find((d) => d.prUrl?.toLowerCase() === url)?.prTitle ||
    data?.prs.find((pr) => pr.url.toLowerCase() === url)?.title
  );
}

// A GitHub pull request link with "#number: title" on hover. With `icon`, the
// PR glyph leads the label inside the link.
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
  const cachedTitle = usePullRequestTitle(href);
  const prTitle = title || cachedTitle;
  const number = href.match(/\/pull\/(\d+)/)?.[1];
  return (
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
}
