import { checkoutRowPath } from "./routes";
import React, { useState } from "react";
import { IconButton } from "./icon_button";
import { LinkIcon } from "./link_icons";

// Unboxed icon button that copies text, confirming with a checkmark.
export function CopyIconButton({
  text,
  label,
  tooltip,
}: {
  text: string;
  label: string;
  tooltip: string;
}) {
  const [copied, setCopied] = useState("");
  return (
    <IconButton
      icon={copied === "Copied" ? "hero-check" : "hero-document-duplicate"}
      label={label}
      tooltip={copied || tooltip}
      plain
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(text);
          setCopied("Copied");
        } catch {
          setCopied("Copy failed");
        }
        window.setTimeout(() => setCopied(""), 1500);
      }}
    />
  );
}

export const CHECKOUTS_ROW_HINT =
  "Go to this checkout's row in the Checkouts table";

export const WORKSPACE_ROW_HINT =
  "Go to this checkout's row in the Workspace table";

// Asks the dashboard to show a checkout's row in the Checkouts table, from
// anywhere on the page: menus, hover cards, the agent inbox and other tables.
export const SHOW_CHECKOUT_ROW = "minions:show-checkout-row";

export function openCheckoutRow(
  event: React.MouseEvent<HTMLAnchorElement>,
  checkoutId: string,
) {
  // Modified clicks keep the browser's default, such as a new tab.
  if (
    event.button !== 0 ||
    event.metaKey ||
    event.ctrlKey ||
    event.shiftKey ||
    event.altKey
  )
    return;
  event.preventDefault();
  window.dispatchEvent(
    new CustomEvent<string>(SHOW_CHECKOUT_ROW, { detail: checkoutId }),
  );
}

// A CheckoutPath link to the checkout's Checkouts row.
export const checkoutRowLink = (checkoutId: string, name: string) => ({
  href: checkoutRowPath(checkoutId),
  label: `View ${name} in Checkouts`,
  hint: CHECKOUTS_ROW_HINT,
  onClick: (event: React.MouseEvent<HTMLAnchorElement>) =>
    openCheckoutRow(event, checkoutId),
});

// Repo icon and short checkout name with the full path on hover and a
// copy-path button, followed by any extra controls. When the name is a link,
// the icon is part of it.
export function CheckoutPath({
  path,
  title,
  nameClassName,
  maxNameLength,
  after,
  link,
}: {
  path: string;
  title?: string | null;
  nameClassName?: string;
  // Longer names are cut with an ellipsis; the tooltip has the full path.
  maxNameLength?: number;
  after?: React.ReactNode;
  // Makes the name a link, e.g. to the checkout's Workspace row. The hint
  // follows the path in the tooltip, saying where the link goes.
  link?: {
    href: string;
    label: string;
    hint: string;
    onClick: (event: React.MouseEvent<HTMLAnchorElement>) => void;
  };
}) {
  const fullName = title || path.split("/").filter(Boolean).at(-1) || path;
  const name =
    maxNameLength && fullName.length > maxNameLength
      ? `${fullName.slice(0, maxNameLength - 1)}…`
      : fullName;
  const nameElement = (
    <strong
      className={`checkout-path-name ${nameClassName || ""}`}
      data-tooltip={link ? `${path}\n${link.hint}` : path}
    >
      {name}
    </strong>
  );
  return (
    <span className="checkout-path">
      {link ? (
        <a
          className="ticket-link checkout-path-link"
          href={link.href}
          aria-label={link.label}
          onClick={link.onClick}
        >
          <LinkIcon kind="checkout" />
          {nameElement}
        </a>
      ) : (
        <>
          <LinkIcon kind="checkout" />
          {nameElement}
        </>
      )}
      <CopyIconButton
        text={path}
        label={`Copy path ${path}`}
        tooltip="Copy full path of checkout"
      />
      {after}
    </span>
  );
}
