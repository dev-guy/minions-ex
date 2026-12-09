import React from "react";
import { ExternalLink } from "./external_link";
import { LinkIcon } from "./link_icons";
import { ticketUrlPrefix } from "./linear_workspace";
import { followLink, ticketRowPath } from "./routes";

export type TicketLinkTicket = {
  identifier: string;
  url?: string | null;
  title?: string | null;
};

export function ticketUrl(ticket: TicketLinkTicket) {
  if (ticket.url) return ticket.url;
  const prefix = ticketUrlPrefix();
  return prefix && prefix + encodeURIComponent(ticket.identifier);
}

// A ticket link with "ID: Title" on hover. The ID opens the ticket's row in
// the Tickets table, or `to` (false: Linear only); the ↗ opens it in Linear.
// With `icon`, the Linear mark leads the ID inside the link.
export function TicketLink({
  ticket,
  icon = false,
  to = ticketRowPath(ticket.identifier),
  children,
}: {
  ticket: TicketLinkTicket;
  icon?: boolean;
  to?: string | false;
  children?: React.ReactNode;
}) {
  const href = ticketUrl(ticket);
  const tooltip = ticket.title && `${ticket.identifier}: ${ticket.title}`;
  const label = children ?? (
    <span className="external-link-label">{ticket.identifier}</span>
  );
  if (!href)
    return to ? (
      <span className="external-link-actions">
        <a
          className="external-link"
          href={to}
          data-tooltip={tooltip || undefined}
          onClick={(event) => followLink(event)}
        >
          {icon && <LinkIcon kind="ticket" />}
          {label}
        </a>
      </span>
    ) : (
      <>{label}</>
    );
  return (
    <ExternalLink
      href={href}
      appHref={to || undefined}
      jumpLabel="Open in Linear"
      tooltip={tooltip}
      copyLabel={`Copy ${ticket.identifier} link`}
      copyTooltip="Copy ticket link"
    >
      {icon && <LinkIcon kind="ticket" />}
      {label}
    </ExternalLink>
  );
}
