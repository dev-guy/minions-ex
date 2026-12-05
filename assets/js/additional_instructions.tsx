import React from "react";
import { ClearButton } from "./clear_button";

export function AdditionalInstructions({
  id,
  value,
  onChange,
  disabled,
  retry = false,
  saved = false,
}: {
  id: string;
  value: string;
  onChange: (value: string) => void;
  disabled?: boolean;
  retry?: boolean;
  // The value is kept in this browser for the next launch.
  saved?: boolean;
}) {
  return (
    <div className="additional-instructions stack-tight">
      <div className="skill-field-label">
        <label htmlFor={id}>
          Additional instructions{saved && " (Saved)"} <small>Optional</small>
        </label>
        {value !== "" && !disabled && (
          <ClearButton
            label="additional instructions"
            inputId={id}
            onClear={() => onChange("")}
          />
        )}
      </div>
      <textarea
        id={id}
        value={value}
        rows={4}
        maxLength={10000}
        disabled={disabled}
        aria-describedby={retry ? `${id}-help` : undefined}
        onChange={(event) => onChange(event.target.value)}
        placeholder="Add context, constraints, or areas to focus on…"
      />
      {retry && (
        <small id={`${id}-help`} className="muted">
          Included when you restart this action. Editing does not send anything
          to the current conversation.
        </small>
      )}
    </div>
  );
}
