import React, { useEffect, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Tree, type NodeRendererProps, type TreeApi } from "react-arborist";
import { rpc, headers, unwrap, type Dashboard, type Ticket } from "./api";

type Folder = { id: string; name: string; children?: Folder[] };
type Directory = {
  path: string;
  kind: "checkout" | "empty" | "nonempty";
  repository: string | null;
  children: Folder[];
};
type Choice = {
  id: string;
  branch: string | null;
  status: string;
  unavailable_reason: string | null;
  branch_mismatch: boolean;
  pull_request: { number: number; url: string; title: string | null } | null;
};

function FolderRow({ node, style }: NodeRendererProps<Folder>) {
  return (
    <div
      style={style}
      className={`workspace-folder-row${node.isSelected ? " selected" : ""}`}
    >
      <button
        type="button"
        className="quiet workspace-folder-expand"
        aria-label={`${node.isOpen ? "Collapse" : "Expand"} ${node.data.name}`}
        onClick={(event) => {
          event.stopPropagation();
          node.toggle();
        }}
        tabIndex={-1}
      >
        <span aria-hidden="true">{node.isOpen ? "▾" : "▸"}</span>
      </button>
      <span className="hero-folder size-4" aria-hidden="true" />
      <span title={node.id}>{node.data.name}</span>
    </div>
  );
}

export function TicketWorkspace({
  ticket,
  mode = "create",
  initialPath = "",
  dashboard,
  close,
  done,
}: {
  ticket?: Ticket;
  mode?: "create" | "add" | "checkout";
  initialPath?: string;
  dashboard: Dashboard;
  close: () => void;
  done: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const tree = useRef<TreeApi<Folder>>(null);
  const [path, setPath] = useState(initialPath);
  const [children, setChildren] = useState<Record<string, Folder[]>>({});
  const [repositoryId, setRepositoryId] = useState("");
  const [folderName, setFolderName] = useState("");
  const [creating, setCreating] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [choices, setChoices] = useState<Choice[] | null>(null);
  const [choice, setChoice] = useState("");
  const roots = dashboard.roots.filter((root) => root.enabled);
  const repositories = [...dashboard.repositories].sort((a, b) =>
    a.name.localeCompare(b.name, undefined, {
      sensitivity: "base",
      numeric: true,
    }),
  );
  const directory = useQuery({
    queryKey: ["workspace-directory", path],
    queryFn: async () =>
      (await unwrap(
        rpc.browseWorkspaceDirectory({ headers: headers(), input: { path } }),
      )) as Directory,
    enabled: !!path,
    retry: false,
    staleTime: 0,
  });
  useEffect(() => {
    dialog.current?.showModal();
    return () => dialog.current?.close();
  }, []);
  useEffect(() => {
    if (directory.data) {
      const data = directory.data;
      setChildren((current) => ({ ...current, [path]: data.children }));
    }
  }, [directory.data, path]);
  useEffect(() => {
    // A newly loaded child may not have been visible when Arborist first selected it.
    if (path)
      tree.current?.setSelection({
        ids: [path],
        anchor: path,
        mostRecent: path,
      });
  }, [path, children]);
  const selectPath = (next: string) => {
    if (busy || next === path) return;
    setPath(next);
    setError("");
    setRepositoryId("");
    setChoices(null);
    setChoice("");
    setFolderName("");
    setCreating(false);
  };
  const loadFolders = async (folderPath: string) => {
    if (busy) return;
    try {
      const listing = (await unwrap(
        rpc.browseWorkspaceDirectory({
          headers: headers(),
          input: { path: folderPath },
        }),
      )) as Directory;
      setChildren((current) => ({
        ...current,
        [folderPath]: listing.children,
      }));
    } catch (error) {
      setError(
        error instanceof Error ? error.message : "Could not read folder",
      );
    }
  };
  const folders = (folder: Folder): Folder => ({
    ...folder,
    children: (children[folder.id] || []).map(folders),
  });
  const data = roots.map((root) => folders({ id: root.path, name: root.path }));
  const current = directory.data;
  const adding = !ticket && mode === "add";
  const checkingOut = !ticket && mode === "checkout";
  const valid =
    !!current &&
    (adding || current.kind !== "nonempty") &&
    !directory.isFetching &&
    !directory.isError;
  return (
    <dialog
      ref={dialog}
      id="ticket-workspace-dialog"
      className="ticket-workspace-dialog"
      aria-labelledby="ticket-workspace-title"
      onCancel={(event) => {
        if (busy) event.preventDefault();
        else close();
      }}
    >
      <h2 id="ticket-workspace-title">
        {ticket
          ? `Choose a directory · ${ticket.identifier}`
          : adding
            ? "Add directory"
            : checkingOut
              ? "Checkout repository"
              : "Create directory"}
      </h2>
      {ticket && <p>{ticket.title}</p>}
      <p>
        {adding
          ? "Select a folder beneath a registered root. Git is optional."
          : checkingOut
            ? "Choose a repository to check out into the selected directory. Use an empty folder or create a new one below."
            : "Select a folder beneath a scan root, or create a new folder there."}
      </p>
      {roots.length === 0 ? (
        <p role="status">
          Add an enabled scan root in Directories before choosing a folder.
        </p>
      ) : (
        <div
          className="workspace-directory-picker"
          aria-label="Workspace directories"
          aria-busy={busy}
        >
          <Tree<Folder>
            ref={tree}
            data={data}
            width="100%"
            height={280}
            rowHeight={36}
            openByDefault={false}
            disableDrag
            disableDrop
            disableEdit
            disableMultiSelection
            selection={path || undefined}
            onSelect={(nodes) => {
              if (nodes[0]) selectPath(nodes[0].id);
            }}
            onToggle={(id) => void loadFolders(id)}
          >
            {FolderRow}
          </Tree>
        </div>
      )}
      {path && (
        <p className="workspace-directory-path">
          <strong>Selected directory</strong>
          <code>{path}</code>
        </p>
      )}
      {directory.isFetching && <p role="status">Checking folder…</p>}
      {directory.isError && (
        <p role="alert">
          {directory.error.message}{" "}
          <button type="button" onClick={() => void directory.refetch()}>
            Retry
          </button>
        </p>
      )}
      {current && !directory.isError && !directory.isFetching && (
        <>
          {current.kind === "checkout" && (
            <p>
              Repository: <strong>{current.repository}</strong>
            </p>
          )}
          {!adding && current.kind === "nonempty" && (
            <p role="status">
              This folder contains entries and is not a supported GitHub
              checkout. Choose another folder or create a new one.
            </p>
          )}
          <button
            id="new-workspace-folder"
            type="button"
            className="secondary"
            aria-busy={busy}
            disabled={busy}
            onClick={() => setCreating((value) => !value)}
          >
            New folder
          </button>
          {creating && (
            <form
              id="create-workspace-folder-form"
              className="workspace-new-folder"
              onSubmit={async (event) => {
                event.preventDefault();
                setBusy(true);
                setError("");
                try {
                  const created = await unwrap(
                    rpc.createWorkspaceDirectory({
                      headers: headers(),
                      input: { parent: path, name: folderName },
                    }),
                  );
                  const listing = (await unwrap(
                    rpc.browseWorkspaceDirectory({
                      headers: headers(),
                      input: { path },
                    }),
                  )) as Directory;
                  setChildren((current) => ({
                    ...current,
                    [path]: listing.children,
                  }));
                  // Selection moves to the newly created folder after its parent refreshes.
                  setPath(created.path as string);
                  setRepositoryId("");
                  setChoices(null);
                  setChoice("");
                  setCreating(false);
                  setFolderName("");
                } catch (error) {
                  setError(
                    error instanceof Error
                      ? error.message
                      : "Could not create folder",
                  );
                } finally {
                  setBusy(false);
                }
              }}
            >
              <label htmlFor="workspace-new-folder-name">Folder name</label>
              <input
                id="workspace-new-folder-name"
                value={folderName}
                required
                disabled={busy}
                onChange={(event) => setFolderName(event.target.value)}
                autoFocus
              />
              <button aria-busy={busy} disabled={busy || !folderName.trim()}>
                Create folder
              </button>
            </form>
          )}
          {!adding && current.kind === "empty" && (
            <label
              className="workspace-repository-choice"
              htmlFor="workspace-clone-repository"
            >
              This folder is empty. Choose a repository to clone into it.
              <select
                id="workspace-clone-repository"
                value={repositoryId}
                disabled={busy}
                onChange={(event) => setRepositoryId(event.target.value)}
              >
                <option value="">Choose a repository</option>
                {repositories.map((repository) => (
                  <option key={repository.id} value={repository.id}>
                    {repository.name}
                  </option>
                ))}
              </select>
              {!dashboard.repositories.length && (
                <span>
                  No repositories are available. Add a scan root containing a
                  GitHub checkout and rescan first.
                </span>
              )}
            </label>
          )}
        </>
      )}
      {choices && (
        <fieldset disabled={busy} id="workspace-reuse-choices">
          <legend>Choose a workspace for this ticket</legend>
          <p>
            Continue an unreserved workspace to keep its branch, pull request,
            status, and history.
          </p>
          {choices.map((item) => (
            <label className="workspace-reuse-choice" key={item.id}>
              <input
                type="radio"
                name="workspace-choice"
                value={item.id}
                disabled={!!item.unavailable_reason}
                checked={choice === item.id}
                onChange={() => setChoice(item.id)}
              />
              <span>
                {item.branch || "No recorded branch"} ·{" "}
                {item.status.replaceAll("_", " ")}
                {item.pull_request && (
                  <a
                    className="external-link"
                    href={item.pull_request.url}
                    target="_blank"
                    rel="noreferrer"
                    data-tooltip={item.pull_request.title || undefined}
                  >
                    {" "}
                    · PR #{item.pull_request.number}
                  </a>
                )}
                {item.unavailable_reason && (
                  <small>{item.unavailable_reason}</small>
                )}
                {item.branch_mismatch && (
                  <small>
                    The selected directory is on another branch. Reserving
                    preserves both branches.
                  </small>
                )}
              </span>
            </label>
          ))}
          <label className="workspace-reuse-choice">
            <input
              type="radio"
              name="workspace-choice"
              value="new"
              checked={choice === "new"}
              onChange={() => setChoice("new")}
            />
            Create a new workspace
          </label>
        </fieldset>
      )}
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
      <div className="dialog-footer">
        <button
          type="button"
          className="secondary"
          aria-busy={busy}
          disabled={busy}
          onClick={close}
        >
          Cancel
        </button>
        <button
          id="confirm-ticket-workspace"
          type="button"
          aria-busy={busy}
          disabled={
            busy ||
            creating ||
            !valid ||
            (!adding && current?.kind === "empty" && !repositoryId) ||
            (!!choices && !choice)
          }
          onClick={async () => {
            setBusy(true);
            setError("");
            try {
              if (adding) {
                await unwrap(
                  rpc.addWorkspaceDirectory({
                    headers: headers(),
                    input: { path },
                  }),
                );
                done();
                close();
                return;
              }
              if (!ticket) {
                await unwrap(
                  rpc.prepareWorkspaceDirectory({
                    headers: headers(),
                    input: { path, repositoryId: repositoryId || undefined },
                  }),
                );
                done();
                close();
                return;
              }
              const result = await unwrap(
                rpc.startTicketWorkspace({
                  headers: headers(),
                  input: {
                    ticketId: ticket.id,
                    path,
                    repositoryId: repositoryId || undefined,
                    workItemId: choice && choice !== "new" ? choice : undefined,
                    createNew: choice === "new",
                  },
                }),
              );
              if (result.requires_work_item_choice) {
                setChoices(result.work_items as Choice[]);
                setChoice("");
                // A clone may now exist: inspect again before the next submission.
                await directory.refetch();
              } else {
                done();
                close();
              }
            } catch (error) {
              setError(
                error instanceof Error
                  ? error.message
                  : "Could not start workspace",
              );
              await directory.refetch();
            } finally {
              setBusy(false);
            }
          }}
        >
          {busy
            ? "Working…"
            : adding
              ? "Add directory"
              : current?.kind === "empty"
                ? ticket
                  ? "Clone and reserve"
                  : checkingOut
                    ? "Checkout repository"
                    : "Clone repository"
                : ticket
                  ? "Reserve directory"
                  : "Add directory"}
        </button>
      </div>
    </dialog>
  );
}
