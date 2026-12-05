import { headers } from "./api";

// The signed-in user's limit, set from their profile once it loads. Matches
// MinionsWeb.IdleTimeout, which also expires the session server-side.
let idleLimitMs = 30 * 60 * 1000;
export function setIdleTimeoutMinutes(minutes: number) {
  if (Number.isFinite(minutes) && minutes > 0)
    idleLimitMs = minutes * 60 * 1000;
}
const pingIntervalMs = 60 * 1000;
const checkIntervalMs = 15 * 1000;
// Shared across tabs, so input in any tab keeps every tab signed in.
const activityKey = "minions.last-activity";
const pingKey = "minions.last-activity-ping";

function read(key: string, fallback: number) {
  try {
    return Number(localStorage.getItem(key)) || fallback;
  } catch {
    return fallback;
  }
}

function write(key: string, value: number) {
  try {
    localStorage.setItem(key, String(value));
  } catch {
    /* Without storage each tab tracks its own activity. */
  }
}

function signOut() {
  const form = document.createElement("form");
  form.method = "post";
  form.action = "/sign-out";
  const fields = {
    _method: "delete",
    _csrf_token:
      document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')
        ?.content || "",
    reason: "idle",
  };
  for (const [name, value] of Object.entries(fields)) {
    const input = document.createElement("input");
    input.type = "hidden";
    input.name = name;
    input.value = value;
    form.append(input);
  }
  document.body.append(form);
  form.submit();
}

// Signs out after the user's idle timeout without keyboard, pointer or scroll input. Polling and
// terminal output do not count; typing into a terminal does.
export function startIdleLogout() {
  let lastActivity = Math.max(Date.now(), read(activityKey, 0));
  let lastPing = read(pingKey, 0);
  let signingOut = false;
  write(activityKey, lastActivity);

  const ping = (now: number) => {
    lastPing = Math.max(lastPing, read(pingKey, 0));
    if (now - lastPing < pingIntervalMs) return;
    lastPing = now;
    write(pingKey, now);
    void fetch("/session/activity", {
      method: "POST",
      headers: headers(),
      credentials: "same-origin",
    })
      .then((response) => {
        // The server already ended the session.
        if (response.redirected || response.status === 401)
          window.location.assign("/sign-in");
      })
      .catch(() => {
        /* The next activity retries. */
      });
  };

  const onActivity = () => {
    if (signingOut) return;
    const now = Date.now();
    // Pointer moves fire constantly; one write a second is plenty.
    if (now - lastActivity < 1000) return;
    lastActivity = now;
    write(activityKey, now);
    ping(now);
  };

  const check = () => {
    if (signingOut) return;
    lastActivity = Math.max(lastActivity, read(activityKey, 0));
    if (Date.now() - lastActivity < idleLimitMs) return;
    signingOut = true;
    signOut();
  };

  for (const event of ["keydown", "pointerdown", "pointermove", "wheel"])
    window.addEventListener(event, onActivity, {
      capture: true,
      passive: true,
    });
  // A tab that slept past the limit signs out as soon as it wakes.
  document.addEventListener("visibilitychange", check);
  window.setInterval(check, checkIntervalMs);
}
