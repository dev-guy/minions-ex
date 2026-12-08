// Minions agent notification hook. Installed by Minions outside any worktree and
// run by Codex, Claude Code or Antigravity hooks as:
//
//   node minions-agent-hook.mjs <spool-dir> <codex|claude_code|antigravity> <permission_request|stop|prompt_submit|question>
//
// It stages a small JSON envelope for Minions and never decides anything: it
// prints nothing and always exits 0, so the agent's own approval prompt and stop
// behave as if no hook ran. Only allowlisted metadata leaves the hook payload;
// a submitted prompt's text and a question's text never do.
import { randomUUID } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const SCHEMA_VERSION = 1;
const MAX_INPUT_BYTES = 1024 * 1024;
const MAX_SPOOL_FILES = 1000;
const DEADLINE_MS = 3000;
const DIAGNOSTIC_INTERVAL_MS = 10_000;
const SAFE_ID = /^[A-Za-z0-9._:-]{1,200}$/;
const SAFE_LABEL = /^[A-Za-z0-9._:-]{1,80}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const KINDS = {
  permission_request: "approval_requested",
  stop: "response_finished",
  prompt_submit: "prompt_submitted",
  question: "question_asked",
};
// Where each provider's payload keeps what the envelope needs. questionTools
// guards a matcher broader than the hook's own. accepts drops events that are not
// one of ours: Antigravity fires PreInvocation before every model call and Stop
// before its turn is fully idle. stopKey is a per-turn key where one exists.
// Antigravity's hooks live in its configuration and run for sessions Minions
// didn't start, so a missing launch ID is expected there and not a diagnostic.
const PROVIDERS = {
  codex: {
    sessionId: (p) => p.session_id,
    toolName: (p) => p.tool_name,
    questionTools: /^request_user_input(_async)?$/,
    stopKey: (p) => p.turn_id,
    accepts: () => true,
    quietWithoutLaunch: false,
  },
  claude_code: {
    sessionId: (p) => p.session_id,
    toolName: (p) => p.tool_name,
    questionTools: /^AskUserQuestion$/,
    stopKey: (p) => p.prompt_id,
    accepts: () => true,
    quietWithoutLaunch: false,
  },
  antigravity: {
    sessionId: (p) => p.conversationId,
    toolName: (p) => p.toolCall?.name,
    questionTools: /^ask_question$/,
    // executionNum repeats across turns, so a finished turn has no stable key.
    stopKey: () => null,
    accepts: (p, kind) =>
      kind === "prompt_submitted"
        ? p.invocationNum === 0
        : kind === "response_finished"
          ? p.fullyIdle === true
          : true,
    quietWithoutLaunch: true,
  },
};

// Whatever happens, the agent continues as if no hook ran.
const done = () => process.exit(0);
setTimeout(done, DEADLINE_MS);
process.on("uncaughtException", done);
process.stdout.on("error", done);

const [spool, provider, event] = process.argv.slice(2);
const spec = Object.hasOwn(PROVIDERS, provider) ? PROVIDERS[provider] : null;

// Records one error code, without any payload, at most every few seconds.
function diagnose(code) {
  try {
    if (!spool) return;
    const file = path.join(path.dirname(spool), "diagnostics.json");
    try {
      const stat = fs.lstatSync(file);
      if (Date.now() - stat.mtimeMs < DIAGNOSTIC_INTERVAL_MS) return;
    } catch {
      /* No earlier diagnostic. */
    }
    writeAtomically(
      path.dirname(file),
      "diagnostics.json",
      JSON.stringify({ code, at: new Date().toISOString() }),
    );
  } catch {
    /* Diagnostics are best effort. */
  }
}

function privateDirectory(dir) {
  const stat = fs.lstatSync(dir);
  return (
    stat.isDirectory() &&
    !stat.isSymbolicLink() &&
    (stat.mode & 0o077) === 0 &&
    (typeof process.getuid !== "function" || stat.uid === process.getuid())
  );
}

function writeAtomically(dir, name, body) {
  const temp = path.join(dir, `.tmp-${randomUUID()}`);
  const { O_WRONLY, O_CREAT, O_EXCL, O_NOFOLLOW } = fs.constants;
  const fd = fs.openSync(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600);
  try {
    fs.writeSync(fd, body);
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
  fs.renameSync(temp, path.join(dir, name));
}

// Reads the hook payload, keeping at most MAX_INPUT_BYTES. The rest is read and
// discarded so the agent never writes into a closed pipe.
function readInput() {
  return new Promise((resolve) => {
    const chunks = [];
    let size = 0;
    let truncated = false;
    process.stdin.on("data", (chunk) => {
      if (size >= MAX_INPUT_BYTES) {
        truncated = true;
        return;
      }
      const room = MAX_INPUT_BYTES - size;
      if (chunk.length > room) truncated = true;
      chunks.push(chunk.subarray(0, room));
      size += Math.min(chunk.length, room);
    });
    process.stdin.on("end", () =>
      resolve({ text: Buffer.concat(chunks).toString("utf8"), truncated }),
    );
    process.stdin.on("error", () => resolve({ text: "", truncated: true }));
  });
}

// For a payload too large to parse, reads top-level string fields from its
// prefix. Escaped quotes inside other values cannot match.
function scalar(text, field) {
  const match = text.match(
    new RegExp(`(?<!\\\\)"${field}"\\s*:\\s*"([A-Za-z0-9._:-]{1,200})"`),
  );
  return match ? match[1] : undefined;
}

function fields(input) {
  if (!input.truncated) {
    try {
      const payload = JSON.parse(input.text);
      if (payload && typeof payload === "object") return payload;
    } catch {
      /* Fall through to the prefix scan. */
    }
  }
  return {
    session_id: scalar(input.text, "session_id"),
    conversationId: scalar(input.text, "conversationId"),
    tool_name: scalar(input.text, "tool_name"),
    turn_id: scalar(input.text, "turn_id"),
    prompt_id: scalar(input.text, "prompt_id"),
  };
}

const safe = (value, pattern) =>
  typeof value === "string" && pattern.test(value) ? value : null;

// A key only where the event's lifecycle makes it stable: one Stop per Codex
// turn or Claude prompt. Approvals carry no tool-call ID, so they get none.
function eventKey(payload, kind) {
  if (kind !== "response_finished") return null;
  return safe(spec.stopKey(payload), SAFE_ID);
}

async function main() {
  const kind = KINDS[event];
  if (!spool || !spec || !kind) return diagnose("bad_hook_arguments");
  const input = await readInput();
  const launchId = process.env.MINIONS_LAUNCH_ID;
  if (!launchId) return spec.quietWithoutLaunch ? undefined : diagnose("missing_launch");
  if (!UUID.test(launchId)) return diagnose("missing_launch");
  const payload = fields(input);
  const sessionId = safe(spec.sessionId(payload), SAFE_ID);
  if (!sessionId) return diagnose(input.truncated ? "oversize_input" : "invalid_payload");
  if (kind === "question_asked" && !spec.questionTools.test(spec.toolName(payload) ?? ""))
    return;
  if (!spec.accepts(payload, kind)) return;
  try {
    if (!privateDirectory(spool)) return diagnose("spool_unsafe");
    if (fs.readdirSync(spool).length >= MAX_SPOOL_FILES) return diagnose("spool_full");
  } catch {
    return diagnose("spool_unavailable");
  }
  const eventId = randomUUID();
  const envelope = {
    schema_version: SCHEMA_VERSION,
    event_id: eventId,
    provider,
    kind,
    launch_id: launchId.toLowerCase(),
    provider_session_id: sessionId,
    provider_event_key: eventKey(payload, kind),
    occurred_at: new Date().toISOString(),
    tool_label:
      kind === "approval_requested" ? safe(spec.toolName(payload), SAFE_LABEL) : null,
  };
  try {
    writeAtomically(spool, `${eventId}.json`, JSON.stringify(envelope));
  } catch {
    diagnose("write_failed");
  }
}

main().then(done, done);
