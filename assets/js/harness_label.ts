// No React or RPC here, so node tests can load it.
type Labeled = { key: string; label: string };

// A harness's label, or its key when no row matches, so an unknown harness is
// shown as itself rather than as some other harness.
export function harnessLabel(
  harnesses: readonly Labeled[] | undefined,
  key: string,
): string {
  return harnesses?.find((harness) => harness.key === key)?.label ?? key;
}

// A harness's chip color token; an unknown key gets the neutral slate.
export function harnessColor(
  harnesses: readonly (Labeled & { color: string })[] | undefined,
  key: string,
): string {
  return harnesses?.find((harness) => harness.key === key)?.color ?? "slate";
}

// The enabled harnesses' labels as prose, in menu order: "Claude, Codex and
// Antigravity". Empty when none is enabled.
export function harnessList(
  harnesses: readonly (Labeled & { enabled: boolean })[] | undefined,
): string {
  const labels = (harnesses ?? []).filter((h) => h.enabled).map((h) => h.label);
  return labels.length < 2
    ? (labels[0] ?? "")
    : `${labels.slice(0, -1).join(", ")} and ${labels[labels.length - 1]}`;
}
