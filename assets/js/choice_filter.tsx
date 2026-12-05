import React from "react";

export type WorkspaceFilterProps = {
  field: string;
  label: string;
  value: string;
  onChange: (value: string) => void;
};

// A labelled row of toggle buttons; pressing the selected one clears it.
export function WorkspaceChoiceFilter({
  field,
  label,
  value,
  onChange,
  options,
  idPrefix = "workspace",
}: WorkspaceFilterProps & {
  options: { value: string; label: string; title?: string }[];
  idPrefix?: string;
}) {
  const id = `${idPrefix}-${field}`;
  const selectedIndex = options.findIndex((option) => option.value === value);
  return (
    <div className="workspace-filter-choice">
      <span className="workspace-filter-label" id={`${id}-label`}>
        {label}
      </span>
      <div
        id={`${id}-filter`}
        className="workspace-segmented-filter"
        role="group"
        aria-labelledby={`${id}-label`}
      >
        {options.map((option, index) => (
          <button
            key={option.value}
            id={`${id}-${option.value.replace(" ", "-")}`}
            type="button"
            aria-pressed={selectedIndex === index}
            title={option.title}
            onClick={() =>
              onChange(selectedIndex === index ? "" : option.value)
            }
            onKeyDown={(event) => {
              const directions: Record<string, number> = {
                ArrowRight: 1,
                ArrowDown: 1,
                ArrowLeft: -1,
                ArrowUp: -1,
              };
              const step = directions[event.key];
              if (!step) return;
              event.preventDefault();
              const next =
                options[(index + step + options.length) % options.length];
              onChange(next.value);
              document
                .getElementById(`${id}-${next.value.replace(" ", "-")}`)
                ?.focus();
            }}
          >
            {option.label}
          </button>
        ))}
      </div>
    </div>
  );
}

export function WorkspaceSearchFilter({
  field,
  label,
  value,
  onChange,
  idPrefix = "workspace",
}: WorkspaceFilterProps & { idPrefix?: string }) {
  const id = `${idPrefix}-${field}-filter`;
  return (
    <div className="workspace-filter-field">
      <label className="workspace-filter-label" htmlFor={id}>
        {label}
      </label>
      <div className="workspace-filter-control">
        <input
          id={id}
          type="search"
          value={value}
          onChange={(event) => onChange(event.target.value)}
        />
        <WorkspaceFilterClear
          field={field}
          label={label.toLowerCase()}
          value={value}
          onClear={() => onChange("")}
          idPrefix={idPrefix}
        />
      </div>
    </div>
  );
}

export function WorkspaceFilterClear({
  field,
  label,
  value,
  onClear,
  idPrefix = "workspace",
}: {
  field: string;
  label: string;
  value: string;
  onClear: () => void;
  idPrefix?: string;
}) {
  if (!value) return null;
  return (
    <button
      id={`clear-${idPrefix}-${field}-filter`}
      type="button"
      className="quiet workspace-filter-clear"
      aria-label={`Clear ${label} filter`}
      title={`Clear ${label} filter`}
      onClick={() => {
        onClear();
        document.getElementById(`${idPrefix}-${field}-filter`)?.focus();
      }}
    >
      <span aria-hidden="true">×</span>
    </button>
  );
}
