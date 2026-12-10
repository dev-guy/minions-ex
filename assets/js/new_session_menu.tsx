import React, { useEffect, useRef, useState } from "react";
import { skillKind, type ActionKind, type SkillDefinition } from "./skills";
import type { Harness } from "./harnesses";

export type SessionType = {
  id: "shell" | ActionKind;
  label: string;
  disabledReason?: string;
};

const isMac = ["Macintosh", "MacIntel", "MacPPC", "Mac68K"].includes(
  window.navigator.platform,
);
// Shift-Cmd-S on Mac, Ctrl-Shift-S elsewhere, where Ctrl-S stays with the terminal.
const newShellShortcut = isMac ? "Shift-Cmd-S" : "Ctrl-Shift-S";
export function isNewShellShortcut(event: KeyboardEvent): boolean {
  return (
    event.key.toLowerCase() === "s" &&
    !event.altKey &&
    (isMac
      ? event.metaKey && event.shiftKey && !event.ctrlKey
      : event.ctrlKey && event.shiftKey && !event.metaKey)
  );
}

// Shell, Harness, then each enabled skill in its Settings order. Harness is
// greyed out when no enabled harness has its CLI installed.
export function sessionTypes({
  harnesses = [],
  skills = [],
  disabledReason,
}: {
  harnesses?: Harness[];
  skills?: SkillDefinition[];
  disabledReason?: string;
} = {}): SessionType[] {
  const enabled = harnesses.filter((harness) => harness.enabled);
  return [
    { id: "shell", label: `Shell (${newShellShortcut})` },
    {
      id: "harness",
      label: "Harness",
      disabledReason: enabled.some((harness) => harness.installed)
        ? disabledReason
        : enabled.length
          ? `Install ${enabled.map((harness) => harness.executable).join(" or ")} and restart Minions`
          : "Enable a harness in Settings → Harnesses",
    },
    ...skills
      .filter((skill) => skill.enabled)
      .map((skill) => ({
        id: skillKind(skill.key),
        label: skill.label,
        disabledReason,
      })),
  ];
}

export function NewSessionMenu({
  id,
  types,
  onSelect,
  variant = "toolbar",
}: {
  id: string;
  types: SessionType[];
  onSelect: (type: SessionType["id"]) => void;
  // "tab" renders the button as the leftmost tab of a session tab strip.
  variant?: "toolbar" | "tab";
}) {
  const [open, setOpen] = useState(false);
  const button = useRef<HTMLButtonElement>(null);
  const menu = useRef<HTMLDivElement>(null);
  const items = () =>
    Array.from(
      menu.current?.querySelectorAll<HTMLButtonElement>(
        '[role="menuitem"]:not(:disabled)',
      ) || [],
    );
  const close = (focus = true) => {
    setOpen(false);
    if (focus) requestAnimationFrame(() => button.current?.focus());
  };
  useEffect(() => {
    if (!open) return;
    items()[0]?.focus();
    const dismiss = (event: MouseEvent) => {
      if (
        !menu.current?.contains(event.target as Node) &&
        !button.current?.contains(event.target as Node)
      )
        close(false);
    };
    document.addEventListener("mousedown", dismiss);
    return () => document.removeEventListener("mousedown", dismiss);
  }, [open]);
  return (
    <span className="new-session-control" data-variant={variant}>
      <button
        ref={button}
        id={`new-session-${id}`}
        type="button"
        className={
          variant === "tab"
            ? "session-new-tab"
            : "secondary terminal-icon-button"
        }
        aria-label="New session"
        data-tooltip="New session"
        aria-haspopup="menu"
        aria-expanded={open}
        aria-controls={open ? `new-session-menu-${id}` : undefined}
        onClick={() => setOpen(!open)}
      >
        <svg
          width="18"
          height="18"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="1.8"
          strokeLinecap="round"
          aria-hidden="true"
        >
          <path d="M12 4v16M4 12h16" />
        </svg>
      </button>
      {open && (
        <div
          ref={menu}
          id={`new-session-menu-${id}`}
          className="new-session-menu"
          role="menu"
          aria-label="New session"
          onKeyDown={(event) => {
            if (event.key === "Escape" || event.key === "Tab") {
              if (event.key === "Escape") {
                event.preventDefault();
                event.stopPropagation();
              }
              close(event.key === "Escape");
              return;
            }
            if (!["ArrowDown", "ArrowUp", "Home", "End"].includes(event.key))
              return;
            event.preventDefault();
            const enabled = items();
            const index = enabled.indexOf(
              document.activeElement as HTMLButtonElement,
            );
            const next =
              event.key === "Home"
                ? 0
                : event.key === "End"
                  ? enabled.length - 1
                  : (index +
                      (event.key === "ArrowDown" ? 1 : -1) +
                      enabled.length) %
                    enabled.length;
            enabled[next]?.focus();
          }}
        >
          {types.map((type) => (
            <button
              key={type.id}
              id={`new-session-${type.id}-${id}`}
              type="button"
              role="menuitem"
              disabled={!!type.disabledReason}
              title={type.disabledReason}
              onClick={() => {
                close(false);
                onSelect(type.id);
              }}
            >
              {type.label}
            </button>
          ))}
        </div>
      )}
    </span>
  );
}
