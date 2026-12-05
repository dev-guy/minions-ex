import React from "react";
import { ClearButton } from "./clear_button";
import {
  fieldVisible,
  type SkillField,
  type SkillValue,
  type SkillValues,
} from "./skills";

// Renders a skill's declared fields; hidden fields are left out entirely.
export function SkillFields({
  idPrefix,
  fields,
  values,
  onChange,
  disabled,
}: {
  idPrefix: string;
  fields: SkillField[];
  values: SkillValues;
  onChange: (name: string, value: SkillValue) => void;
  disabled?: boolean;
}) {
  return (
    <>
      {fields
        .filter((field) => fieldVisible(field, values))
        .map((field) => (
          <SkillFieldInput
            key={field.name}
            id={`${idPrefix}-${field.name}`}
            field={field}
            value={values[field.name] ?? null}
            onChange={(value) => onChange(field.name, value)}
            disabled={disabled}
          />
        ))}
    </>
  );
}

function FieldLabel({ field }: { field: SkillField }) {
  return (
    <>
      {field.label}
      {!field.required && field.kind !== "boolean" && <small> Optional</small>}
    </>
  );
}

const hasValue = (value: SkillValue) =>
  value !== null &&
  value !== "" &&
  !(Array.isArray(value) && value.length === 0);

// A text-like field: its label and Clear button share a row above the control.
function ControlField({
  id,
  field,
  clear,
  help,
  children,
}: {
  id: string;
  field: SkillField;
  clear: React.ReactNode;
  help: React.ReactNode;
  children: React.ReactNode;
}) {
  return (
    <div className="skill-field skill-field-control">
      <div className="skill-field-label">
        <label htmlFor={id}>
          <FieldLabel field={field} />
        </label>
        {clear}
      </div>
      {children}
      {help}
    </div>
  );
}

function SkillFieldInput({
  id,
  field,
  value,
  onChange,
  disabled,
}: {
  id: string;
  field: SkillField;
  value: SkillValue;
  onChange: (value: SkillValue) => void;
  disabled?: boolean;
}) {
  const help = field.help ? <small>{field.help}</small> : null;
  const options = field.options ?? [];
  // Optional fields with a value can be emptied in one click.
  const clear =
    !field.required && !disabled && hasValue(value) ? (
      <ClearButton
        label={field.label}
        inputId={id}
        onClear={() => onChange(null)}
      />
    ) : null;
  switch (field.kind) {
    case "boolean":
      return (
        <label className="agent-yolo-toggle skill-field" htmlFor={id}>
          <input
            id={id}
            type="checkbox"
            checked={value === true}
            onChange={(event) => onChange(event.target.checked)}
            disabled={disabled}
          />{" "}
          {field.label}
          {help}
        </label>
      );
    case "select":
      return options.length <= 5 ? (
        <fieldset
          className="skill-field skill-field-group"
          id={id}
          disabled={disabled}
        >
          <legend>
            <FieldLabel field={field} />
          </legend>
          {clear}
          <div className="agent-review-mode">
            {options.map((option) => (
              <label key={option.value}>
                <input
                  type="radio"
                  name={id}
                  value={option.value}
                  checked={value === option.value}
                  onChange={() => onChange(option.value)}
                />{" "}
                {option.label}
              </label>
            ))}
          </div>
          {help}
        </fieldset>
      ) : (
        <ControlField id={id} field={field} clear={clear} help={help}>
          <select
            id={id}
            value={typeof value === "string" ? value : ""}
            onChange={(event) => onChange(event.target.value || null)}
            disabled={disabled}
          >
            <option value="">Choose…</option>
            {options.map((option) => (
              <option key={option.value} value={option.value}>
                {option.label}
              </option>
            ))}
          </select>
        </ControlField>
      );
    case "multiselect": {
      const chosen = Array.isArray(value) ? value : [];
      return (
        <fieldset
          className="skill-field skill-field-group"
          id={id}
          disabled={disabled}
        >
          <legend>
            <FieldLabel field={field} />
          </legend>
          {clear}
          <div className="skill-choices">
            {options.map((option) => (
              <label key={option.value} className="skill-choice">
                <input
                  type="checkbox"
                  checked={chosen.includes(option.value)}
                  onChange={(event) =>
                    onChange(
                      event.target.checked
                        ? [...chosen, option.value]
                        : chosen.filter((v) => v !== option.value),
                    )
                  }
                />
                <span>{option.label}</span>
              </label>
            ))}
          </div>
          {help}
        </fieldset>
      );
    }
    case "integer":
      return (
        <ControlField id={id} field={field} clear={clear} help={help}>
          <input
            id={id}
            type="number"
            step={1}
            min={field.min ?? undefined}
            max={field.max ?? undefined}
            required={field.required}
            placeholder={field.placeholder ?? undefined}
            value={value === null ? "" : String(value)}
            onChange={(event) =>
              onChange(
                event.target.value === "" ? null : Number(event.target.value),
              )
            }
            disabled={disabled}
          />
        </ControlField>
      );
    default: {
      const text = typeof value === "string" ? value : "";
      const common = {
        id,
        required: field.required,
        maxLength: 10000,
        placeholder: field.placeholder ?? undefined,
        value: text,
        disabled,
      };
      return (
        <ControlField id={id} field={field} clear={clear} help={help}>
          {field.multiline ? (
            <textarea
              {...common}
              rows={3}
              wrap="soft"
              onChange={(event) => onChange(event.target.value)}
            />
          ) : (
            <input
              {...common}
              // The server checks the whole value; this is an early hint only.
              pattern={
                field.kind === "pattern"
                  ? (field.pattern ?? undefined)
                  : undefined
              }
              onChange={(event) => onChange(event.target.value)}
            />
          )}
        </ControlField>
      );
    }
  }
}
