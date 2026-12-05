import React, { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";
import { ModelLibrary, ModelPicker, modelsKey, type Harness } from "./models";
import { ReviewCheckAgent } from "./review_check_agent";
import type { SkillDefinition } from "./skills";

type Settings = {
  name: string;
  model: string;
  effort: string;
  harness?: string | null;
};

type AgentProfile = {
  name: string;
  title: string;
  description: string;
  defaultModel?: string;
  defaultEffort?: string;
  // Unsaved settings fall back to this profile's, as launches do.
  inheritsFrom?: string;
};

type ProfileGroup = {
  agent: Harness;
  title: string;
  defaultModel: string;
  defaultEffort: string;
  efforts: string[];
  profiles: AgentProfile[];
};

// The Pull Request Assessment is a built-in action. It runs on one harness at a
// time (chosen on its own subtab), and each harness keeps its own model and effort.
const prAssessmentProfile = (
  name: string,
  defaultModel?: string,
  defaultEffort?: string,
): AgentProfile => ({
  name,
  title: "Pull Request Assessment",
  description:
    "Read-only check of outstanding feedback, failed checks, and merge conflicts. Its skill is set in Settings → Skills.",
  defaultModel,
  defaultEffort,
});

// Skills run on either harness; each harness keeps its own settings per skill.
// A skill without its own settings uses the plain agent's.
const profileGroups = (skills: SkillDefinition[]): ProfileGroup[] => [
  {
    agent: "codex",
    title: "Codex",
    defaultModel: "gpt-6.1-sol",
    defaultEffort: "high",
    efforts: ["low", "medium", "high", "xhigh", "max", "ultra"],
    profiles: [
      {
        name: "codex",
        title: "Codex",
        description:
          "Plain Codex conversations, and skills without their own settings.",
      },
      prAssessmentProfile("review_check", "gpt-5.6-sol", "medium"),
      ...skills.map((skill) => ({
        name: skill.key,
        title: skill.label,
        description: `Runs $${skill.skill}.`,
        inheritsFrom: "codex",
      })),
    ],
  },
  {
    agent: "claude",
    title: "Claude",
    defaultModel: "claude-opus-5-5",
    defaultEffort: "medium",
    // Claude's CLI has no "ultra" effort.
    efforts: ["low", "medium", "high", "xhigh", "max"],
    profiles: [
      {
        name: "claude",
        title: "Claude",
        description:
          "Plain Claude Code conversations, and skills without their own settings.",
      },
      prAssessmentProfile("claude_review_check"),
      ...skills.map((skill) => ({
        name: `claude_${skill.key}`,
        title: skill.label,
        description: `Runs /${skill.skill}.`,
        inheritsFrom: "claude",
      })),
    ],
  },
];

const subtabs = [
  { id: "library", label: "Model library" },
  { id: "codex", label: "Codex" },
  { id: "claude", label: "Claude" },
  { id: "pr-health", label: "Pull request assessment" },
] as const;
type Subtab = (typeof subtabs)[number]["id"];

export function AgentProfileSettings({
  settings,
  skills,
}: {
  settings: Settings[];
  skills: SkillDefinition[];
}) {
  const [tab, setTab] = useState<Subtab>("codex");
  const groups = profileGroups(skills);

  return (
    <section className="panel settings-note">
      <h2>Models &amp; reasoning effort</h2>
      <p className="muted">
        Codex and Claude keep separate models for each action. Changes apply to
        new runs; an open terminal keeps its current model until you change it
        with /model.
      </p>
      <div
        className="terminal-view-tabs model-subtabs"
        role="tablist"
        aria-label="Model settings"
      >
        {subtabs.map(({ id, label }, index) => (
          <button
            key={id}
            id={`models-${id}-tab`}
            type="button"
            role="tab"
            aria-selected={tab === id}
            aria-controls={`models-${id}-panel`}
            tabIndex={tab === id ? 0 : -1}
            onClick={() => setTab(id)}
            onKeyDown={(event) => {
              if (
                !["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)
              )
                return;
              event.preventDefault();
              const nextIndex =
                event.key === "Home"
                  ? 0
                  : event.key === "End"
                    ? subtabs.length - 1
                    : (index +
                        (event.key === "ArrowRight" ? 1 : -1) +
                        subtabs.length) %
                      subtabs.length;
              const next = subtabs[nextIndex].id;
              setTab(next);
              document.getElementById(`models-${next}-tab`)?.focus();
            }}
          >
            {label}
          </button>
        ))}
      </div>
      {groups.map((group) => (
        <div
          key={group.agent}
          id={`models-${group.agent}-panel`}
          role="tabpanel"
          aria-labelledby={`models-${group.agent}-tab`}
          hidden={tab !== group.agent}
        >
          <ProfileGroupSettings group={group} settings={settings} />
        </div>
      ))}
      <div
        id="models-pr-health-panel"
        role="tabpanel"
        aria-labelledby="models-pr-health-tab"
        hidden={tab !== "pr-health"}
      >
        <PrAssessmentAgent settings={settings} />
      </div>
      <div
        id="models-library-panel"
        role="tabpanel"
        aria-labelledby="models-library-tab"
        hidden={tab !== "library"}
      >
        <ModelLibrary />
      </div>
    </section>
  );
}

function ProfileGroupSettings({
  group,
  settings,
}: {
  group: ProfileGroup;
  settings: Settings[];
}) {
  const [selected, setSelected] = useState(group.profiles[0].name);
  const profile =
    group.profiles.find((p) => p.name === selected) ?? group.profiles[0];
  const selectId = `${group.agent}-profile-select`;

  return (
    <div className="agent-profile-group">
      <label className="agent-profile-select" htmlFor={selectId}>
        Action
        <select
          id={selectId}
          value={profile.name}
          onChange={(event) => setSelected(event.target.value)}
        >
          {group.profiles.map((p) => (
            <option key={p.name} value={p.name}>
              {p.title}
            </option>
          ))}
        </select>
      </label>
      {/* Remount per profile so the form starts from that profile's settings. */}
      <ProfileForm
        key={profile.name}
        group={group}
        profile={profile}
        settings={settings}
      />
    </div>
  );
}

function PrAssessmentAgent({ settings }: { settings: Settings[] }) {
  const agent: Harness =
    settings.find((s) => s.name === "review_check")?.harness === "claude"
      ? "claude"
      : "codex";

  return (
    <div className="agent-profile-group">
      <ReviewCheckAgent agent={agent} />
      <p className="muted">
        Its model and reasoning effort are set per agent on the Codex and Claude
        tabs.
      </p>
    </div>
  );
}

function ProfileForm({
  group,
  profile,
  settings,
}: {
  group: ProfileGroup;
  profile: AgentProfile;
  settings: Settings[];
}) {
  const cache = useQueryClient();
  const own = settings.find((s) => s.name === profile.name);
  const inherited = settings.find((s) => s.name === profile.inheritsFrom);
  const savedModel =
    own?.model ||
    inherited?.model ||
    profile.defaultModel ||
    group.defaultModel;
  const savedEffort =
    own?.effort ||
    inherited?.effort ||
    profile.defaultEffort ||
    group.defaultEffort;

  const [model, setModel] = useState(savedModel);
  const [effort, setEffort] = useState(savedEffort);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);

  const dirty = model.trim() !== savedModel || effort !== savedEffort;
  const formId = `${profile.name.replaceAll("_", "-")}-agent-form`;

  const save = async (event: React.FormEvent) => {
    event.preventDefault();
    setSaving(true);
    setError("");
    setSaved(false);
    try {
      await unwrap(
        rpc.configureReviewAgent({
          headers: headers(),
          input: {
            profile: profile.name,
            model: model.trim(),
            effort,
          },
        }),
      );
      await cache.invalidateQueries({ queryKey: ["dashboard"] });
      // A newly entered model joins the list.
      void cache.invalidateQueries({ queryKey: modelsKey });
      setSaved(true);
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
        {!own && profile.inheritsFrom && (
          <> Uses {group.title}'s settings until you save its own.</>
        )}
      </p>
      <div className="agent-profile-fields">
        <label>
          Model
          <ModelPicker
            id={`${formId}-model`}
            harness={group.agent}
            value={model}
            onChange={(value) => {
              setModel(value);
              setSaved(false);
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
              setSaved(false);
            }}
          >
            {group.efforts.map((value) => (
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
        {saved && !dirty && (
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
