import React from "react";
import { CopyIconButton } from "./directory_path";
import { followLink } from "./routes";

// A link to a page outside the app (Linear, GitHub), with an optional tooltip
// and a copy-link button. With `appHref`, the label opens that page in the
// app instead, and a separate ↗ jump link opens the outside page in a new tab.
export function ExternalLink({
  href,
  appHref,
  jumpLabel,
  tooltip,
  copyLabel,
  copyTooltip,
  children,
}: {
  href: string;
  appHref?: string;
  // Names the outside page, as in "Open in Linear".
  jumpLabel?: string;
  tooltip?: string | null;
  copyLabel: string;
  copyTooltip: string;
  children: React.ReactNode;
}) {
  return (
    <span className="external-link-actions">
      {appHref ? (
        <>
          <a
            className="external-link"
            href={appHref}
            data-tooltip={tooltip || undefined}
            onClick={(event) => followLink(event)}
          >
            {children}
          </a>
          <a
            className="external-link external-jump-link"
            href={href}
            target="_blank"
            rel="noreferrer"
            aria-label={jumpLabel}
            data-tooltip={jumpLabel}
          >
            <span aria-hidden="true">↗</span>
          </a>
        </>
      ) : (
        <a
          className="external-link"
          href={href}
          target="_blank"
          rel="noreferrer"
          data-tooltip={tooltip || undefined}
        >
          {children} <span aria-hidden="true">↗</span>
        </a>
      )}
      <CopyIconButton text={href} label={copyLabel} tooltip={copyTooltip} />
    </span>
  );
}
