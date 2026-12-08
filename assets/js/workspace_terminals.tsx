import { SessionHistoryButtons } from "./terminal_history_menu";
import { useOpenShell } from "./new_workspace_terminal";
import { AgentDialog, AgentSessionActions } from "./agent_actions";
import { useSkillDefinitions, type ActionKind } from "./skills";
import { harnessLabel, useHarnesses } from "./harnesses";
import { useWorkspaceSessions, sessionKey } from "./workspace_session_switcher";
import React, { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { SessionTabs } from "./session_tabs";
import { lastVisitedSession } from "./terminal_history";
import {
  isNewShellShortcut,
  sessionTypes,
  type SessionType,
} from "./new_session_menu";
import { TerminalViewTabs, type TerminalView } from "./terminal_view_tabs";
import { TerminalHelp } from "./terminal_help";
import { TerminalComment } from "./terminal_comment";
import {
  TerminalSettings,
  type TerminalPreferences,
} from "./terminal_settings";
import { headers, rpc, unwrap, type Dashboard } from "./api";
import { EmbeddedTerminal } from "./embedded_terminal";
import { WorkItemStatusSelect } from "./work_item_status";
import { registerSessionPanel, showingSession } from "./session_panel";
import { IconButton } from "./icon_button";
import {
  setSessionFullScreen,
  useBrowserFullScreen,
  useSessionFullScreen,
} from "./session_full_screen";
import { CopyIconButton, directoryRowLink } from "./directory_path";
import {
  WorkspaceContextHeader,
  type WorkspaceContext,
} from "./workspace_context";

type Shell = {
  session_id: string;
  name: string;
  status: string;
  closed: boolean;
};
type Directory = Pick<
  Dashboard["directories"][number],
  "id" | "title" | "path"
> & {
  prUrl?: string | null;
  branch?: string | null;
  repositoryId?: string | null;
};
export function WorkspaceTerminals({
  workItemId,
  repository = "",
  directory,
  ticket,
  openNew = false,
  launch,
  onClose,
  disabled = false,
  initialSession,
}: {
  initialSession?: { sessionId: string; kind: "agent" | "shell" };
  workItemId?: string | null;
  repository?: string;
  directory: Directory;
  ticket?: WorkspaceContext["ticket"];
  openNew?: boolean;
  // Opens the launch form; a new sequence reopens the same kind.
  launch?: { kind: ActionKind; sequence: number } | null;
  onClose?: () => void;
  disabled?: boolean;
}) {
  const [launchKind, setLaunchKind] = useState<ActionKind | null>(null);
  const skills = useSkillDefinitions();
  const harnesses = useHarnesses();
  const workspaceSessions = useWorkspaceSessions(directory.id);
  const [selectedAgent, setSelectedAgent] = useState<string | null>(
    initialSession?.kind === "agent" ? initialSession.sessionId : null,
  );
  const sessions = workspaceSessions.query;
  const [browsing, setBrowsing] = useState(!!initialSession);
  const [selected, setSelected] = useState<string | null>(
    initialSession?.kind === "shell" ? initialSession.sessionId : null,
  );
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [view, setView] = useState<TerminalView>("terminal");
  const fullScreen = useSessionFullScreen();
  const [terminalPreview, setTerminalPreview] =
    useState<TerminalPreferences | null>(null);
  const viewId = `workspace-terminal-${directory.id}`;
  const terminals = workspaceSessions.terminals;
  const current =
    terminals.find((terminal) => terminal.session_id === selected) ||
    terminals[0];
  const agent = workspaceSessions.sessions.find(
    (session) =>
      session.kind === "agent" && session.sessionId === selectedAgent,
  );
  const activeSession = agent
    ? { session_id: agent.sessionId, name: agent.name, status: agent.status }
    : current;
  const visible = (openNew || browsing) && !launchKind;
  const dialog = useRef<HTMLDivElement>(null);
  const overlay = useRef<HTMLDivElement>(null);
  const selectSession = (key: string) => {
    setView("terminal");
    setTerminalPreview(null);
    if (key.startsWith("agent:")) setSelectedAgent(key.slice(6));
    else {
      setSelectedAgent(null);
      setSelected(key.slice(6));
    }
  };
  const openShell = useOpenShell(directory.id);
  const cache = useQueryClient();
  // Re-detects the branch's PR on GitHub, e.g. after one was opened mid-session.
  const refreshPr = useMutation({
    mutationFn: () =>
      unwrap(
        rpc.refreshDirectory({
          headers: headers(),
          input: { directoryId: directory.id },
        }),
      ),
    onMutate: () => setError(""),
    onError: (error) => setError(error.message),
    onSettled: () => cache.invalidateQueries({ queryKey: ["dashboard"] }),
  });
  const startSession = async (type: SessionType["id"]) => {
    if (type !== "shell") {
      setLaunchKind(type);
      return;
    }
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      const terminal = await openShell();
      selectSession(`shell:${terminal.session_id}`);
    } catch (error) {
      setError((error as Error).message);
    } finally {
      setBusy(false);
    }
  };
  const close = () => {
    setBrowsing(false);
    onClose?.();
    setError("");
  };

  const closeRef = useRef(close);
  closeRef.current = close;
  const startSessionRef = useRef(startSession);
  startSessionRef.current = startSession;
  // The new-shell shortcut runs in capture, before the terminal sees the key;
  // preventDefault keeps the browser's own action (such as Save) away.
  useEffect(() => {
    if (!visible) return;
    const handle = (event: KeyboardEvent) => {
      if (isNewShellShortcut(event)) {
        event.preventDefault();
        event.stopPropagation();
        if (!event.repeat) void startSessionRef.current("shell");
      }
    };
    document.addEventListener("keydown", handle, true);
    return () => document.removeEventListener("keydown", handle, true);
  }, [visible]);
  useEffect(() => {
    if (visible) return registerSessionPanel(() => closeRef.current());
  }, [visible]);
  useEffect(() => {
    if (launch) setLaunchKind(launch.kind);
  }, [launch]);
  useEffect(() => {
    if (openNew) {
      setBrowsing(true);
      void startSession("shell");
    }
  }, [openNew]);
  useBrowserFullScreen(visible && fullScreen);
  const fullScreenRef = useRef(fullScreen);
  fullScreenRef.current = fullScreen;
  useEffect(() => {
    if (!visible) return;
    const previous = document.activeElement as HTMLElement | null;
    dialog.current?.focus();
    const handle = (event: KeyboardEvent) => {
      // Esc never closes the panel in full screen; use the button or Close.
      if (
        event.key === "Escape" &&
        !fullScreenRef.current &&
        !(event.target as Element)?.closest(".agent-terminal")
      ) {
        event.preventDefault();
        close();
      }
      // The panel is a page section beside the sidebar; only full screen
      // keeps focus inside it.
      if (event.key !== "Tab" || !fullScreenRef.current || !dialog.current)
        return;
      const elements = Array.from(
        dialog.current.querySelectorAll<HTMLElement>(
          'summary:not([aria-disabled="true"]), button:not(:disabled), input:not(:disabled), select:not(:disabled), textarea, a[href], [tabindex="0"]',
        ),
      ).filter((element) => element.getClientRects().length > 0);
      const first = elements[0],
        last = elements[elements.length - 1];
      if (
        event.shiftKey &&
        (document.activeElement === first ||
          document.activeElement === dialog.current)
      ) {
        event.preventDefault();
        last?.focus();
      } else if (
        !event.shiftKey &&
        (document.activeElement === last ||
          document.activeElement === dialog.current)
      ) {
        event.preventDefault();
        first?.focus();
      }
    };
    document.addEventListener("keydown", handle);
    return () => {
      document.removeEventListener("keydown", handle);
      previous?.focus();
    };
  }, [visible]);

  const tmuxSession = agent
    ? sessions.data?.runs.find((run) => run.session_id === agent.sessionId)
    : current;
  const tmuxInfo =
    tmuxSession && `${tmuxSession.tmux_name}\n${tmuxSession.tmux_socket}`;
  const currentSessionKey = agent
    ? sessionKey(agent)
    : activeSession
      ? `shell:${activeSession.session_id}`
      : null;
  useEffect(() => {
    if (visible && currentSessionKey) return showingSession(currentSessionKey);
  }, [visible, currentSessionKey]);
  // The terminal box's top border takes the selected tab's color.
  const activeSessionColor = workspaceSessions.sessions.find(
    (session) => sessionKey(session) === currentSessionKey,
  )?.color;
  // With no sessions left the strip still shows +, so the panel stays open.
  const sessionTabs = (
    <SessionTabs
      directoryId={directory.id}
      sessions={workspaceSessions.sessions}
      selected={currentSessionKey}
      onSelect={(session) => selectSession(sessionKey(session))}
      disabled={busy}
      newSession={{
        types: sessionTypes({
          harnesses: harnesses.data,
          skills: skills.data,
          disabledReason: disabled
            ? "Wait for the current action to finish."
            : undefined,
        }),
        onSelect: (type) => void startSession(type),
      }}
    />
  );

  return (
    <>
      {launchKind && (
        <AgentDialog
          workItemId={workItemId}
          repository={repository}
          directory={{ ...directory, prUrl: directory.prUrl ?? null }}
          ticket={ticket ? { ...ticket, url: ticket.url ?? null } : undefined}
          kind={launchKind}
          close={() => setLaunchKind(null)}
          onStarted={(run) => {
            setLaunchKind(null);
            setBrowsing(true);
            selectSession(`agent:${run.session_id}`);
          }}
        />
      )}
      {!initialSession && workspaceSessions.sessions.length > 0 && (
        <button
          id={`workspace-sessions-${directory.id}`}
          className="secondary small session-count-button"
          title="Open sessions"
          aria-label={`Open sessions for ${directory.title || directory.path}`}
          onClick={() => {
            const sessions = workspaceSessions.sessions;
            selectSession(
              sessionKey(
                lastVisitedSession(directory.id, sessions) || sessions[0],
              ),
            );
            setBrowsing(true);
          }}
        >
          <span className="session-count">
            {workspaceSessions.sessions.length}
          </span>
          Sessions
        </button>
      )}
      {visible &&
        createPortal(
          <div
            ref={overlay}
            className={`app-shell agent-overlay ${fullScreen ? "agent-overlay-fullscreen" : "session-view"}`}
          >
            <div
              ref={dialog}
              className={`agent-dialog agent-dialog-wide ${activeSession || sessions.isSuccess ? "agent-dialog-terminal" : ""} ${fullScreen ? "agent-dialog-fullscreen" : ""}`}
              role={fullScreen ? "dialog" : "region"}
              aria-modal={fullScreen || undefined}
              aria-labelledby={`terminal-title-${directory.id}`}
              tabIndex={-1}
            >
              <header className="agent-heading">
                <div>
                  <div className="terminal-title-line">
                    <WorkspaceContextHeader
                      showPath={false}
                      leading={
                        <span className="terminal-title-icons">
                          <SessionHistoryButtons
                            id={`session-history-${directory.id}`}
                            current={currentSessionKey}
                            onSelect={close}
                            disabled={busy}
                          />
                        </span>
                      }
                      directory={directory}
                      directoryLink={directoryRowLink(
                        directory.id,
                        directory.title || directory.path,
                      )}
                      ticket={agent ? agent.ticket || ticket : ticket}
                      prUrl={directory.prUrl || agent?.prUrl}
                      afterPr={
                        <IconButton
                          id={`refresh-pr-${directory.id}`}
                          icon="hero-arrow-path"
                          label={
                            refreshPr.isPending
                              ? "Refreshing PR link…"
                              : "Refresh PR link"
                          }
                          disabled={refreshPr.isPending}
                          busy={refreshPr.isPending}
                          onClick={() => refreshPr.mutate()}
                        />
                      }
                      trailing={
                        tmuxInfo && (
                          <span className="terminal-title-icons">
                            <IconButton
                              id={`tmux-session-info-${directory.id}`}
                              icon="hero-information-circle"
                              label={`tmux session ${tmuxInfo}`}
                              tooltip={tmuxInfo}
                            />
                            <CopyIconButton
                              text={tmuxInfo}
                              label="Copy tmux session and server"
                              tooltip="Copy tmux session and server"
                            />
                          </span>
                        )
                      }
                    />
                    {/* Status and comment share the first line when they fit and wrap below it otherwise. */}
                    {workItemId && (
                      <WorkItemStatusSelect workItemId={workItemId} />
                    )}
                    <TerminalComment directoryId={directory.id} />
                    {/* The session tab shows the name; keep it for screen readers. */}
                    <h2
                      id={`terminal-title-${directory.id}`}
                      className="sr-only"
                    >
                      {activeSession?.name || "Terminal sessions"}
                    </h2>
                  </div>
                </div>
                <TerminalViewTabs id={viewId} view={view} onChange={setView} />
              </header>
              {sessions.isPending && <p role="status">Loading terminals…</p>}
              {sessions.isError && (
                <p role="alert">Could not load terminals.</p>
              )}
              {error && (
                <p className="agent-error" role="alert">
                  {error}
                </p>
              )}
              {(activeSession || sessions.isSuccess) && (
                <>
                  <div
                    className="agent-tab-panel"
                    role="tabpanel"
                    id={`${viewId}-settings-panel`}
                    aria-labelledby={`${viewId}-settings-tab`}
                    hidden={view !== "settings"}
                  >
                    <TerminalSettings
                      compact
                      idPrefix={`terminal-${activeSession?.session_id ?? directory.id}`}
                      onPreview={setTerminalPreview}
                      onSaved={() => setTerminalPreview(null)}
                    />
                    {agent && (
                      <AgentSessionActions sessionId={agent.sessionId} />
                    )}
                  </div>
                  <TerminalHelp id={viewId} active={view === "help"} />
                  <div
                    className="agent-tab-panel"
                    role="tabpanel"
                    id={`${viewId}-terminal-panel`}
                    aria-labelledby={`${viewId}-terminal-tab`}
                    hidden={view !== "terminal"}
                    style={
                      {
                        "--active-session-color":
                          activeSessionColor ?? undefined,
                      } as React.CSSProperties
                    }
                  >
                    {activeSession ? (
                      <EmbeddedTerminal
                        key={activeSession.session_id}
                        sessionId={activeSession.session_id}
                        sessionTabs={sessionTabs}
                        fullScreen={fullScreen}
                        onToggleFullScreen={() =>
                          setSessionFullScreen(!fullScreen)
                        }
                        historyContext={{
                          directoryId: directory.id,
                          directoryName:
                            directory.title ||
                            directory.path.split("/").filter(Boolean).at(-1) ||
                            directory.path,
                          path: directory.path,
                          name: activeSession.name,
                          ticket: agent?.ticket || ticket,
                        }}
                        shell={!agent}
                        label={
                          agent
                            ? `${harnessLabel(harnesses.data, agent.harness ?? "")} terminal`
                            : "Workspace terminal"
                        }
                        onClosed={() => {
                          const next = workspaceSessions.sessions.find(
                            (session) =>
                              session.sessionId !== activeSession.session_id,
                          );
                          if (!next) {
                            setSelectedAgent(null);
                            setSelected(null);
                            return;
                          }
                          setSelectedAgent(
                            next.kind === "agent" ? next.sessionId : null,
                          );
                          if (next.kind === "shell")
                            setSelected(next.sessionId);
                          setView("terminal");
                          setTerminalPreview(null);
                        }}
                        fontPreferences={terminalPreview ?? undefined}
                      />
                    ) : (
                      <>
                        {sessionTabs}
                        <section
                          className="agent-terminal-section"
                          aria-label="Workspace terminal"
                        >
                          <p className="terminal-empty-state">
                            No open sessions. Use + to start one.
                          </p>
                        </section>
                      </>
                    )}
                  </div>
                </>
              )}
            </div>
          </div>,
          document.body,
        )}
    </>
  );
}
