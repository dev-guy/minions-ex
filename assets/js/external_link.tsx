import React from "react";
import { CopyIconButton } from "./directory_path";

// Opens a link in a new tab, with an optional tooltip and a copy-link button.
export function ExternalLink({
  href,
  tooltip,
  copyLabel,
  copyTooltip,
  children,
}: {
  href: string;
  tooltip?: string | null;
  copyLabel: string;
  copyTooltip: string;
  children: React.ReactNode;
}) {
  return (
    <span className="external-link-actions">
      <a
        className="external-link"
        href={href}
        target="_blank"
        rel="noreferrer"
        data-tooltip={tooltip || undefined}
      >
        {children} <span aria-hidden="true">↗</span>
      </a>
      <CopyIconButton text={href} label={copyLabel} tooltip={copyTooltip} />
    </span>
  );
}
