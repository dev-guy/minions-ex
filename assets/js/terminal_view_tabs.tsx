import React from "react";

const views = ["terminal", "settings", "help"] as const;
export type TerminalView = (typeof views)[number];
const labels = {
  terminal: "Session",
  settings: "Settings",
  help: "Help",
};

export function TerminalViewTabs({
  id,
  view,
  onChange,
}: {
  id: string;
  view: TerminalView;
  onChange: (view: TerminalView) => void;
}) {
  return (
    <div
      className="terminal-view-tabs session-view-tabs"
      role="tablist"
      aria-label="Session view"
    >
      {views.map((tab, index) => (
        <button
          key={tab}
          id={`${id}-${tab}-tab`}
          type="button"
          role="tab"
          title={
            tab === "terminal"
              ? "Show session"
              : tab === "settings"
                ? "Terminal settings"
                : "Terminal help"
          }
          aria-selected={view === tab}
          aria-controls={`${id}-${tab}-panel`}
          // Each tab is a Tab stop, so Tab steps Session → Settings → Help;
          // the arrow keys also move between them.
          tabIndex={0}
          onClick={() => onChange(tab)}
          onKeyDown={(event) => {
            if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key))
              return;
            event.preventDefault();
            const next =
              event.key === "Home"
                ? "terminal"
                : event.key === "End"
                  ? "help"
                  : views[
                      (index +
                        (event.key === "ArrowRight" ? 1 : -1) +
                        views.length) %
                        views.length
                    ];
            onChange(next);
            document.getElementById(`${id}-${next}-tab`)?.focus();
          }}
        >
          {labels[tab]}
        </button>
      ))}
    </div>
  );
}
