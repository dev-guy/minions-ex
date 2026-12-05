import React from "react";

// Empties an optional input. Shown only while the input has a value; the
// input with `inputId`, if it can take focus, gets it back afterward.
export function ClearButton({
  label,
  inputId,
  onClear,
  disabled,
}: {
  label: string;
  inputId?: string;
  onClear: () => void;
  disabled?: boolean;
}) {
  return (
    <button
      type="button"
      className="clear-field"
      aria-label={`Clear ${label}`}
      title={`Clear ${label}`}
      disabled={disabled}
      onClick={() => {
        onClear();
        if (inputId) document.getElementById(inputId)?.focus();
      }}
    >
      Clear
    </button>
  );
}
