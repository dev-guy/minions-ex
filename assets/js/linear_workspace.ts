// The Linear workspace slug from Settings → Linear. The page's meta tag gives the
// value at load; the Integrations list keeps it current after a change.
let linearWorkspace: string | undefined;

export function setLinearWorkspace(workspace: string | null | undefined) {
  linearWorkspace = workspace ?? "";
}

function workspace() {
  linearWorkspace ??=
    typeof document === "undefined"
      ? ""
      : (document.querySelector<HTMLMetaElement>(
          'meta[name="linear-workspace"]',
        )?.content ?? "");
  return linearWorkspace;
}

// Where a ticket ID links when Linear didn't supply a URL; null without a workspace.
export function ticketUrlPrefix() {
  const slug = workspace();
  return slug ? `https://linear.app/${encodeURIComponent(slug)}/issue/` : null;
}
