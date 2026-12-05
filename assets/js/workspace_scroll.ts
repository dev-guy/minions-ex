export function scrollToWorkspaceDirectory(hash: string) {
  if (
    !/^#((workspace|directories|tickets)-directory-|pull-request-row-)/.test(
      hash,
    )
  )
    return;
  const row = document.getElementById(hash.slice(1));
  if (!row) return;
  const scroller = row.closest<HTMLElement>(".table-scroll");
  if (scroller) {
    const topbarHeight =
      row
        .closest(".app-shell")
        ?.querySelector(".topbar")
        ?.getBoundingClientRect().height || 0;
    const headerHeight =
      scroller.querySelector("thead")?.getBoundingClientRect().height || 0;
    // The Directories view's tab bar sticks under the app header too.
    const tabBarHeight =
      row
        .closest(".app-shell")
        ?.querySelector(".directories-button-bar")
        ?.getBoundingClientRect().height || 0;
    const navigationHeight =
      scroller
        .closest(".directory-panel")
        ?.querySelector(".workspace-directory-navigation")
        ?.getBoundingClientRect().height || 0;
    window.scrollTo({
      top:
        window.scrollY +
        row.getBoundingClientRect().top -
        topbarHeight -
        tabBarHeight -
        headerHeight -
        navigationHeight -
        12,
      behavior: "instant",
    });
  } else {
    row.scrollIntoView({ block: "start", behavior: "instant" });
  }
  row.focus({ preventScroll: true });
}

// Shows a checkout's Workspace row, even when the URL already points at it
// and setting the hash again would not fire hashchange.
export function showWorkspaceDirectory(directoryId: string) {
  const hash = `#workspace-directory-${directoryId}`;
  if (window.location.hash !== hash) {
    window.location.hash = hash;
    return;
  }
  // The dashboard clears this hash's filters and scrolls once the row renders.
  window.dispatchEvent(new HashChangeEvent("hashchange"));
}
