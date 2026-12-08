import { useQuery } from "@tanstack/react-query";
import { rpc, headers, unwrap } from "./api";

export type SkillOption = { value: string; label: string };
export type SkillFieldKind =
  "boolean" | "select" | "multiselect" | "integer" | "text" | "pattern";
// Where a choice field reads its options when the form opens, instead of a fixed list.
export type SkillOptionSource = "releases" | "tags" | "branches";
export type SkillField = {
  name: string;
  label: string;
  kind: SkillFieldKind;
  required: boolean;
  options: SkillOption[] | null;
  optionsFrom: SkillOptionSource | null;
  pattern: string | null;
  min: number | null;
  max: number | null;
  multiline: boolean;
  default: string | null;
  showIf: string | null;
  help: string | null;
  placeholder: string | null;
};
export type SkillDefinition = {
  id: string;
  key: string;
  label: string;
  description: string;
  skill: string;
  template: string;
  fields: SkillField[];
  requires: ("pr" | "ticket")[];
  branchNot: string[];
  samplePrompts: string[];
  // Harness keys it runs on; empty means every harness that runs skills.
  harnesses: string[];
  position: number;
  enabled: boolean;
};
export type SkillValue = boolean | number | string | string[] | null;
export type SkillValues = Record<string, SkillValue>;

// A plain session on a harness, or a skill definition.
export type ActionKind = `harness:${string}` | `skill:${string}`;
export const skillKind = (key: string): ActionKind => `skill:${key}`;
export const harnessKind = (key: string): ActionKind => `harness:${key}`;
export const skillKeyOf = (kind: ActionKind) =>
  kind.startsWith("skill:") ? kind.slice("skill:".length) : null;
export const harnessKeyOf = (kind: ActionKind) =>
  kind.startsWith("harness:") ? kind.slice("harness:".length) : null;

export const skillsKey = ["skill-definitions"];

export function useSkillDefinitions() {
  return useQuery({
    queryKey: skillsKey,
    queryFn: async () =>
      (await unwrap(
        rpc.listSkillDefinitions({
          headers: headers(),
          fields: [
            "id",
            "key",
            "label",
            "description",
            "skill",
            "template",
            "requires",
            "branchNot",
            "samplePrompts",
            "harnesses",
            "position",
            "enabled",
            {
              fields: [
                "name",
                "label",
                "kind",
                "required",
                "pattern",
                "min",
                "max",
                "multiline",
                "default",
                "showIf",
                "help",
                "placeholder",
                "optionsFrom",
                { options: ["value", "label"] },
              ],
            },
          ],
        }),
      )) as SkillDefinition[],
    staleTime: 60_000,
  });
}

export function fieldVisible(field: SkillField, values: SkillValues) {
  if (!field.showIf) return true;
  return field.showIf.startsWith("!")
    ? values[field.showIf.slice(1)] !== true
    : values[field.showIf] === true;
}

const blank = (value: SkillValue | undefined) =>
  value === null ||
  value === undefined ||
  (typeof value === "string" && value.trim() === "") ||
  (Array.isArray(value) && value.length === 0);

// Required visible fields the user still has to fill in. The server validates fully.
export function missingFields(fields: SkillField[], values: SkillValues) {
  return fields.filter(
    (field) =>
      field.required &&
      field.kind !== "boolean" &&
      fieldVisible(field, values) &&
      blank(values[field.name]),
  );
}
