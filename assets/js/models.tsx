import React, { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { rpc, headers, unwrap } from "./api";

export type Harness = "codex" | "claude";
// Codex and Claude are harnesses, not models; each runs only its vendor's models.
export const harnessVendor: Record<Harness, string> = {
  codex: "OpenAI",
  claude: "Anthropic",
};

export const modelsKey = ["model-vendors"];

export function useModelVendors() {
  return useQuery({
    queryKey: modelsKey,
    queryFn: async () => {
      const vendors = await unwrap(
        rpc.listModelVendors({
          headers: headers(),
          fields: ["id", "name", { models: ["id", "name"] }],
          sort: "name",
        }),
      );
      return vendors.map((vendor) => ({
        ...vendor,
        models: [...vendor.models].sort((a, b) => a.name.localeCompare(b.name)),
      }));
    },
  });
}

const otherModel = "__other__";

// Pick a saved model for the harness's vendor, or choose "Other…" to type a new one.
export function ModelPicker({
  id,
  harness,
  value,
  onChange,
}: {
  id: string;
  harness: Harness;
  value: string;
  onChange: (model: string) => void;
}) {
  const vendors = useModelVendors();
  const [custom, setCustom] = useState(false);
  const saved =
    vendors.data
      ?.find((v) => v.name === harnessVendor[harness])
      ?.models.map((m) => m.name) ?? [];
  // Keep a configured model selectable even before it is saved to the list.
  const names =
    !custom && value && !saved.includes(value) ? [value, ...saved] : saved;
  return (
    <span className="model-picker">
      <select
        id={id}
        aria-label="Model"
        required
        value={custom ? otherModel : value}
        onChange={(event) => {
          const choice = event.target.value;
          setCustom(choice === otherModel);
          onChange(choice === otherModel ? "" : choice);
        }}
      >
        {!value && !custom && (
          <option value="" disabled>
            {vendors.isPending ? "Loading models…" : "Select a model…"}
          </option>
        )}
        {names.map((name) => (
          <option key={name} value={name}>
            {name}
          </option>
        ))}
        <option value={otherModel}>Other…</option>
      </select>
      {custom && (
        <input
          id={`${id}-new`}
          required
          autoFocus
          autoComplete="off"
          aria-label="New model name"
          placeholder={`New ${harnessVendor[harness]} model`}
          value={value}
          onChange={(event) => onChange(event.target.value)}
        />
      )}
    </span>
  );
}

// ModelPicker for uncontrolled forms that submit through FormData.
export function ModelField({
  name,
  harness,
  defaultValue,
}: {
  name: string;
  harness: Harness;
  defaultValue: string;
}) {
  const [value, setValue] = useState(defaultValue);
  return (
    <>
      <ModelPicker
        id={`model-field-${name}`}
        harness={harness}
        value={value}
        onChange={setValue}
      />
      <input type="hidden" name={name} value={value.trim()} />
    </>
  );
}

export function ModelLibrary() {
  const cache = useQueryClient();
  const vendors = useModelVendors();
  const [error, setError] = useState("");
  const refresh = () => cache.invalidateQueries({ queryKey: modelsKey });
  const add = useMutation({
    mutationFn: (input: { name: string; vendorId: string }) =>
      unwrap(rpc.createModel({ headers: headers(), input, fields: ["id"] })),
    onSuccess: refresh,
    onError: (e) => setError(e.message || "Could not add the model"),
  });
  const remove = useMutation({
    mutationFn: (id: string) =>
      unwrap(rpc.destroyModel({ headers: headers(), identity: id })),
    onSuccess: refresh,
    onError: (e) => setError(e.message || "Could not remove the model"),
  });
  return (
    <section className="panel settings-note" id="model-library">
      <h2>Model list</h2>
      <p className="muted">
        Models offered when you choose one. A model you enter with Other… for a
        run or a setting is added automatically. Codex lists OpenAI models;
        Claude lists Anthropic models.
      </p>
      {vendors.isPending && <p role="status">Loading models…</p>}
      {vendors.error && (
        <p role="alert" className="error">
          {vendors.error.message}
        </p>
      )}
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
      {vendors.data?.map((vendor) => (
        <div
          key={vendor.id}
          className="agent-profile-group"
          id={`model-vendor-${vendor.name.toLowerCase()}`}
        >
          <h3>{vendor.name}</h3>
          <ul className="model-list">
            {vendor.models.length === 0 && (
              <li className="muted">No models yet.</li>
            )}
            {vendor.models.map((model) => (
              <li key={model.id}>
                <code>{model.name}</code>
                <button
                  type="button"
                  className="secondary"
                  id={`remove-model-${model.id}`}
                  aria-label={`Remove ${model.name}`}
                  disabled={remove.isPending}
                  onClick={() => {
                    setError("");
                    remove.mutate(model.id);
                  }}
                >
                  Remove
                </button>
              </li>
            ))}
          </ul>
          <form
            className="model-add"
            id={`add-model-${vendor.name.toLowerCase()}`}
            onSubmit={(event) => {
              event.preventDefault();
              const form = event.currentTarget;
              const name = String(new FormData(form).get("name") || "").trim();
              if (!name) return;
              setError("");
              add.mutate(
                { name, vendorId: vendor.id },
                { onSuccess: () => form.reset() },
              );
            }}
          >
            <input
              name="name"
              required
              autoComplete="off"
              aria-label={`New ${vendor.name} model`}
              placeholder={`Add ${vendor.name} model`}
            />
            <button className="secondary" disabled={add.isPending}>
              Add
            </button>
          </form>
        </div>
      ))}
    </section>
  );
}
