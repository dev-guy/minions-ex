import React, { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

// Chooses whether Codex or Claude runs PR health checks. Each keeps its own model
// and effort, shown below the choice. The skill is on the Skills tab.
export function ReviewCheckAgent({
  agent,
  id = "review-check-agent",
  legend = "Pull Request Assessment runs on",
}: {
  agent: "codex" | "claude";
  id?: string;
  legend?: string;
}) {
  const cache = useQueryClient();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");

  const choose = async (next: "codex" | "claude") => {
    setSaving(true);
    setError("");
    try {
      await unwrap(
        rpc.setReviewCheckAgent({ headers: headers(), input: { agent: next } }),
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
      {(["codex", "claude"] as const).map((value) => (
        <label key={value}>
          <input
            type="radio"
            name={id}
            value={value}
            checked={agent === value}
            onChange={() => void choose(value)}
          />
          {value === "codex" ? "Codex" : "Claude"}
        </label>
      ))}
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
    </fieldset>
  );
}
