import React from "react";

// Small Heroicon button with a tooltip, boxed unless `plain`. Pass the icon class as a literal
// (e.g. "hero-eye") so Tailwind generates it.
export function IconButton({
  icon,
  label,
  tooltip = label,
  id,
  disabled = false,
  busy = false,
  danger = false,
  plain = false,
  onClick,
}: {
  icon: string;
  label: string;
  tooltip?: string;
  id?: string;
  disabled?: boolean;
  busy?: boolean;
  // Turns red on hover, for destructive actions such as Delete.
  danger?: boolean;
  // No border or background, just the icon.
  plain?: boolean;
  // Leave out for a button that only shows its tooltip.
  onClick?: () => void;
}) {
  return (
    <button
      id={id}
      type="button"
      className={[
        "table-icon-button table-icon-button-small",
        danger && "table-icon-button-danger",
        plain && "table-icon-button-plain",
      ]
        .filter(Boolean)
        .join(" ")}
      aria-label={label}
      data-tooltip={tooltip}
      disabled={disabled}
      aria-busy={busy || undefined}
      onClick={onClick}
    >
      <span className={`${icon} size-3.5`} aria-hidden="true" />
    </button>
  );
}
