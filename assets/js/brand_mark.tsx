import React, { useEffect, useRef } from "react";
import { animateBrandMark } from "./brand_mark_animation";

// The sidebar minion. The box is baked into the image, so a copy clipped to the box's window
// moves over a backdrop that hides the still minion beneath it.
export function BrandMark() {
  const ref = useRef<HTMLSpanElement>(null);
  useEffect(
    () => (ref.current ? animateBrandMark(ref.current) : undefined),
    [],
  );
  return (
    <span className="brand-mark" ref={ref}>
      <img src="/images/minion-user.png" width="52" height="45" alt="" />
      <span className="brand-window" aria-hidden="true">
        <img src="/images/minion-user.png" width="52" height="45" alt="" />
        {/* The window as a 3×3 sliding-tile puzzle, shown only while it plays. */}
        <span className="brand-puzzle">
          {Array.from({ length: 9 }, (_, tile) => (
            <span key={tile} />
          ))}
        </span>
      </span>
    </span>
  );
}
