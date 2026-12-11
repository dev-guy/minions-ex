import React, { useEffect, useRef, useState } from "react";
import { jumpButtonPositions } from "./jump_button";

// Distance from the viewport top to just below the app header, or below the
// view's tab bar, which sticks under it.
const topbarBottom = (element: Element) => {
  const shell = element.closest(".app-shell");
  return Math.max(
    shell?.querySelector(".topbar")?.getBoundingClientRect().bottom || 0,
    shell?.querySelector(".sticky-tab-bar")?.getBoundingClientRect().bottom ||
      0,
  );
};

type Placement = { top: number; left: number; width: number };

// Place right after a panel's filters. Once the panel's top, where its filters
// start, scrolls under the app header, blinking up arrows float below the
// header, like the Workspace's, and bring the filters back.
export function JumpToFilters({
  id,
  scope = ".panel",
  onShow,
}: {
  id: string;
  // Called first, such as to expand collapsed filters.
  onShow?: () => void;
  // The element whose top the arrows scroll back to.
  scope?: string;
}) {
  const marker = useRef<HTMLSpanElement>(null);
  const [placement, setPlacement] = useState<Placement | null>(null);
  useEffect(() => {
    const anchor = marker.current!;
    const panel = anchor.closest<HTMLElement>(scope) || anchor.parentElement!;
    const update = () => {
      // Below the margin kept above the panel, on views that keep one.
      const shell = anchor.closest<HTMLElement>(".app-shell");
      const gap = shell
        ? parseFloat(getComputedStyle(shell).getPropertyValue("--panel-gap")) ||
          0
        : 0;
      const header = topbarBottom(anchor) + gap;
      const rect = panel.getBoundingClientRect();
      const clipped = rect.top < header && rect.bottom > header + 60;
      setPlacement((current) => {
        if (!clipped) return null;
        const next = { top: header + 8, left: rect.left, width: rect.width };
        return current &&
          current.top === next.top &&
          current.left === next.left &&
          current.width === next.width
          ? current
          : next;
      });
    };
    window.addEventListener("scroll", update, { passive: true });
    window.addEventListener("resize", update);
    update();
    return () => {
      window.removeEventListener("scroll", update);
      window.removeEventListener("resize", update);
    };
  }, [scope]);
  const showFilters = () => {
    onShow?.();
    const anchor = marker.current!;
    const panel = anchor.closest<HTMLElement>(scope) || anchor.parentElement!;
    window.scrollTo({
      top:
        window.scrollY +
        panel.getBoundingClientRect().top -
        topbarBottom(panel) -
        24,
      behavior: "instant",
    });
  };
  return (
    <>
      <span
        ref={marker}
        className="jump-to-filters-anchor"
        aria-hidden="true"
      />
      {placement && (
        <div
          className="jump-to-filters"
          style={{
            top: placement.top,
            left: placement.left,
            width: placement.width,
          }}
        >
          {jumpButtonPositions.map((position) =>
            position === "center" ? (
              <button
                key={position}
                id={id}
                type="button"
                className="jump-button workspace-jump-to-top"
                aria-label="Show filters"
                aria-describedby={`${id}-hint`}
                onClick={showFilters}
              >
                <span className="hero-arrow-up size-5" aria-hidden="true" />
                <span
                  id={`${id}-hint`}
                  className="jump-button-hint"
                  role="tooltip"
                >
                  Show filters
                </span>
              </button>
            ) : (
              <button
                key={position}
                type="button"
                className={`jump-button workspace-jump-to-top jump-button-${position}`}
                tabIndex={-1}
                aria-hidden="true"
                onClick={showFilters}
              >
                <span className="hero-arrow-up size-5" aria-hidden="true" />
              </button>
            ),
          )}
        </div>
      )}
    </>
  );
}
