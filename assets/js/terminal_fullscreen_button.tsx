import React from "react";

export function TerminalFullscreenButton({
  active,
  onClick,
}: {
  active: boolean;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      className="secondary terminal-icon-button terminal-fullscreen-button"
      aria-label={active ? "Exit full screen" : "Full screen"}
      title={active ? "Exit full screen" : "Full screen"}
      aria-pressed={active}
      onClick={onClick}
    >
      <svg
        width="16"
        height="16"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth="1.75"
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
      >
        <path
          d={
            active
              ? "M3 8h5V3M16 3v5h5M21 16h-5v5M8 21v-5H3"
              : "M8 3H3v5M16 3h5v5M21 16v5h-5M8 21H3v-5"
          }
        />
      </svg>
    </button>
  );
}
