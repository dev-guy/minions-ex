import React, { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import { harnessLabel, useHarnesses } from "./harnesses";

// Chooses which harness runs pull request assessments, among enabled harnesses
// that can. Each keeps its own model and effort; the skill is on the Skills tab.
export function ReviewCheckAgent({
  harnessKey,
  id = "review-check-agent",
  legend = "Pull Request Assessment runs on",
}: {
  // The harness chosen now, or null when none is.
  harnessKey: string | null;
  id?: string;
  legend?: string;
}) {
  const cache = useQueryClient();
  const harnesses = useHarnesses();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const choices = (harnesses.data ?? []).filter(
    (h) => h.enabled && h.capabilities.prAssessment,
  );

  const choose = async (next: string) => {
    setSaving(true);
    setError("");
    try {
      await unwrap(
        rpc.setReviewCheckHarness({
          headers: headers(),
          input: { harness: next },
        }),
      );
      await cache.invalidateQueries({ queryKey: ["dashboard"] });
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not save");
    } finally {
      setSaving(false);
    }
  };

  return (
    <fieldset
      id={id}
      className="review-check-agent"
      aria-busy={saving}
      disabled={saving}
    >
      <legend>{legend}</legend>
      {choices.map((harness) => (
        <label key={harness.key}>
          <input
            type="radio"
            name={id}
            id={`${id}-${harness.key}`}
            value={harness.key}
            checked={harnessKey === harness.key}
            onChange={() => void choose(harness.key)}
          />
          {harness.label}
        </label>
      ))}
      {harnessKey && !choices.some((h) => h.key === harnessKey) && (
        <p className="muted" role="status">
          {harnessLabel(harnesses.data, harnessKey)} runs them now, but it is
          turned off or can&apos;t assess pull requests. Choose another.
        </p>
      )}
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
    </fieldset>
  );
}
