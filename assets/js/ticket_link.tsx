import React from "react";
import { ExternalLink } from "./external_link";
import { LinkIcon } from "./link_icons";
import { ticketUrlPrefix } from "./linear_workspace";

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

// A Linear ticket link with "ID: Title" on hover. With `icon`, the Linear
// mark leads the ID inside the link.
export function TicketLink({
  ticket,
  icon = false,
  children,
}: {
  ticket: TicketLinkTicket;
  icon?: boolean;
  children?: React.ReactNode;
}) {
  const href = ticketUrl(ticket);
  const label = children ?? (
    <span className="external-link-label">{ticket.identifier}</span>
  );
  if (!href) return <>{label}</>;
  return (
    <ExternalLink
      href={href}
      tooltip={ticket.title && `${ticket.identifier}: ${ticket.title}`}
      copyLabel={`Copy ${ticket.identifier} link`}
      copyTooltip="Copy ticket link"
    >
      {icon && <LinkIcon kind="ticket" />}
      {label}
    </ExternalLink>
  );
}
