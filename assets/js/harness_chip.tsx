import React from "react";
import { harnessLabel, useHarnesses } from "./harnesses";
import { harnessColor } from "./harness_label";

// A harness's label in its palette color. A key with no row shows itself in
// slate, never as some other harness.
export function HarnessChip({
  harnessKey,
  id,
}: {
  harnessKey: string;
  id?: string;
}) {
  const harnesses = useHarnesses().data;
  return (
    <span
      id={id}
      className="harness-chip"
      data-color={harnessColor(harnesses, harnessKey)}
    >
      {harnessLabel(harnesses, harnessKey)}
    </span>
  );
}
