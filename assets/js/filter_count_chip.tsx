import React from "react";

// How many filters are applied, with a circled x that clears them.
export function FilterCountChip({
  id,
  count,
  clearLabel,
  onClear,
}: {
  id: string;
  count: number;
  clearLabel: string;
  onClear: () => void;
}) {
  if (count === 0) return null;
  return (
    <span className="workspace-filter-count filter-count-chip">
      {count} {count === 1 ? "filter" : "filters"}
      <button
        id={id}
        type="button"
        className="filter-count-clear"
        aria-label={clearLabel}
        title={clearLabel}
        onClick={(event) => {
          // Inside a <summary>, a click would also open or close its menu.
          event.preventDefault();
          event.stopPropagation();
          onClear();
        }}
      >
        <span className="hero-x-circle-mini size-3.5" aria-hidden="true" />
      </button>
    </span>
  );
}
