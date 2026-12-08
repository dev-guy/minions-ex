import React, { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import { ModelLibrary, ModelPicker, modelsKey } from "./models";
import { ReviewCheckAgent } from "./review_check_agent";
import { useHarnesses, type Harness } from "./harnesses";
import type { SkillDefinition } from "./skills";

// One harness's saved model and effort for one profile.
type Settings = {
  harness: string;
  profile: string;
  model: string;
  effort: string;
};

type AgentProfile = {
  // "plain", "review_check" or a skill's key.
  profile: string;
  title: string;
  description: string;
};

// The profiles a harness has: plain sessions, pull request assessment where it
// can run them, and each skill allowed on it.
function harnessProfiles(
  harness: Harness,
  skills: SkillDefinition[],
): AgentProfile[] {
  return [
    {
      profile: "plain",
      title: "Plain sessions",
      description: `Plain ${harness.label} sessions, and skills without their own settings.`,
    },
    ...(harness.capabilities.prAssessment
      ? [
          {
            profile: "review_check",
            title: "Pull Request Assessment",
            description:
              "Read-only check of outstanding feedback, failed checks, and merge conflicts.",
          },
        ]
      : []),
    ...(harness.capabilities.skills
      ? skills
          .filter(
            (skill) =>
              skill.harnesses.length === 0 ||
              skill.harnesses.includes(harness.key),
          )
          .map((skill) => ({
            profile: skill.key,
            title: skill.label,
            description: `Runs ${harness.skillPrefix}${skill.skill}.`,
          }))
      : []),
  ];
}

// A profile's own row, then the harness's plain row, then the harness's
// defaults: the order launches use.
function resolve(harness: Harness, profile: string, settings: Settings[]) {
  const row = (p: string) =>
    settings.find((s) => s.harness === harness.key && s.profile === p);
  const own = row(profile);
  const fallback = own ?? (profile === "plain" ? undefined : row("plain"));
  return {
    own,
    model: fallback?.model ?? harness.defaultModel ?? "",
    effort: fallback?.effort ?? harness.defaultEffort,
  };
}

const lastHarnessKey = "minions.models-harness";

export function AgentProfileSettings({
  settings,
  skills,
  reviewCheckHarness,
}: {
  settings: Settings[];
  skills: SkillDefinition[];
  reviewCheckHarness: string | null;
}) {
  const harnesses = useHarnesses();
  const enabled = (harnesses.data ?? []).filter((h) => h.enabled);
  const [chosen, setChosen] = useState<string | null>(() => {
    try {
      return localStorage.getItem(lastHarnessKey);
    } catch {
      return null;
    }
  });
  const harness = enabled.find((h) => h.key === chosen) ?? enabled[0];

  return (
    <section className="panel settings-note">
      <h2>Models &amp; reasoning effort</h2>
      <p className="muted">
        Each harness keeps its own models, and its own model and effort for each
        action. Changes apply to new runs; an open terminal keeps its current
        model.
      </p>
      {harnesses.isPending && <p role="status">Loading harnesses…</p>}
      {harnesses.error && (
        <p role="alert" className="error">
          {harnesses.error.message}
        </p>
      )}
      {harness && (
        <>
          <label className="agent-profile-select" htmlFor="models-harness">
            Harness
            <select
              id="models-harness"
              value={harness.key}
              onChange={(event) => {
                setChosen(event.target.value);
                try {
                  localStorage.setItem(lastHarnessKey, event.target.value);
                } catch {
                  /* The page opens on the first harness next time. */
                }
              }}
            >
              {enabled.map((h) => (
                <option key={h.key} value={h.key}>
                  {h.label}
                </option>
              ))}
            </select>
          </label>
          {/* Remount per harness so every form starts from its settings. */}
          <HarnessSettings
            key={harness.key}
            harness={harness}
            settings={settings}
            skills={skills}
          />
        </>
      )}
      <div className="agent-profile-group" id="models-pr-assessment">
        <ReviewCheckAgent harnessKey={reviewCheckHarness} />
        <p className="muted">
          Its model and reasoning effort are that harness&apos;s Pull Request
          Assessment settings above. Its skill is set in Settings → Skills.
        </p>
      </div>
    </section>
  );
}

function HarnessSettings({
  harness,
  settings,
  skills,
}: {
  harness: Harness;
  settings: Settings[];
  skills: SkillDefinition[];
}) {
  const profiles = harnessProfiles(harness, skills);
  const [selected, setSelected] = useState(profiles[0].profile);
  const profile = profiles.find((p) => p.profile === selected) ?? profiles[0];
  const selectId = `${harness.key}-profile-select`;

  return (
    <>
      <ModelLibrary harnessKey={harness.key} />
      <div className="agent-profile-group" id={`models-${harness.key}-panel`}>
        <h3>Actions</h3>
        <label className="agent-profile-select" htmlFor={selectId}>
          Action
          <select
            id={selectId}
            value={profile.profile}
            onChange={(event) => setSelected(event.target.value)}
          >
            {profiles.map((p) => (
              <option key={p.profile} value={p.profile}>
                {p.title}
              </option>
            ))}
          </select>
        </label>
        {/* Remount per profile so the form starts from that profile's settings. */}
        <ProfileForm
          key={profile.profile}
          harness={harness}
          profile={profile}
          settings={settings}
        />
      </div>
    </>
  );
}

function ProfileForm({
  harness,
  profile,
  settings,
}: {
  harness: Harness;
  profile: AgentProfile;
  settings: Settings[];
}) {
  const cache = useQueryClient();
  const saved = resolve(harness, profile.profile, settings);
  const [model, setModel] = useState(saved.model);
  const [effort, setEffort] = useState(saved.effort);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [done, setDone] = useState(false);

  const dirty = model.trim() !== saved.model || effort !== saved.effort;
  const formId = `${harness.key}-${profile.profile.replaceAll("_", "-")}-agent-form`;

  const save = async (event: React.FormEvent) => {
    event.preventDefault();
    setSaving(true);
    setError("");
    setDone(false);
    try {
      await unwrap(
        rpc.configureReviewAgent({
          headers: headers(),
          input: {
            harness: harness.key,
            profile: profile.profile,
            model: model.trim(),
            effort,
          },
        }),
      );
      await cache.invalidateQueries({ queryKey: ["dashboard"] });
      // A newly entered model joins the list.
      void cache.invalidateQueries({ queryKey: modelsKey });
      setDone(true);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not save settings");
    } finally {
      setSaving(false);
    }
  };

  return (
    <form
      id={formId}
      className="agent-profile"
      onSubmit={save}
      aria-busy={saving}
    >
      <p className="muted">
        {profile.description}
        {!saved.own && profile.profile !== "plain" && (
          <> Uses the plain session settings until you save its own.</>
        )}
      </p>
      <div className="agent-profile-fields">
        <label>
          Model
          <ModelPicker
            id={`${formId}-model`}
            harnessKey={harness.key}
            value={model}
            onChange={(value) => {
              setModel(value);
              setDone(false);
            }}
          />
        </label>
        <label>
          Reasoning effort
          <select
            id={`${formId}-effort`}
            value={effort}
            onChange={(event) => {
              setEffort(event.target.value);
              setDone(false);
            }}
          >
            {harness.efforts.map((value) => (
              <option key={value} value={value}>
                {value}
              </option>
            ))}
          </select>
        </label>
      </div>
      <div className="agent-profile-actions">
        <button
          id={`${formId}-save`}
          type="submit"
          disabled={saving || !dirty || !model.trim()}
        >
          {saving ? "Saving…" : "Save settings"}
        </button>
        {done && !dirty && (
          <span className="muted" role="status">
            Saved
          </span>
        )}
        {error && (
          <span className="error" role="alert">
            {error}
          </span>
        )}
      </div>
    </form>
  );
}
