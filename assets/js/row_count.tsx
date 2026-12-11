import React from "react";

// A table's row count for its filter panel: the shown rows in a chip, then
// "of Y" while filters hide some, then the noun for what a row is.
export function RowCount({
  shown,
  total,
  filtering,
  noun,
  plural = `${noun}s`,
}: {
  shown: number;
  total: number;
  filtering: boolean;
  noun: string;
  plural?: string;
}) {
  const count = filtering ? total : shown;
  return (
    <span className="row-count">
      <span className="row-count-chip">{shown}</span>
      {filtering && <span className="muted"> of {total}</span>}
      <span className="muted"> {count === 1 ? noun : plural}</span>
    </span>
  );
}
