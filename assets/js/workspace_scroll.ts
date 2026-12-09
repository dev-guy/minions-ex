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
    // The view's tab bar, as in Directories and Tickets, sticks under the app
    // header too.
    const tabBarHeight =
      row
        .closest(".app-shell")
        ?.querySelector(".sticky-tab-bar")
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
