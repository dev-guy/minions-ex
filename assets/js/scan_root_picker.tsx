import React, { useEffect, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { headers, rpc, unwrap } from "./api";

type Listing = {
  path: string;
  parent: string;
  children: { path: string; name: string }[];
};

export function ScanRootPicker({
  close,
  done,
}: {
  close: () => void;
  done: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [path, setPath] = useState<string | null>(null);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const listing = useQuery({
    queryKey: ["scan-root-directory", path],
    queryFn: async () =>
      (await unwrap(
        rpc.browseScanRoots({
          headers: headers(),
          input: { path },
        }),
      )) as Listing,
    retry: false,
  });
  useEffect(() => {
    const element = dialog.current;
    element?.showModal();
    return () => element?.close();
  }, []);
  useEffect(() => {
    if (listing.data) setInput(listing.data.path);
  }, [listing.data]);
  const navigate = (next: string) => {
    setError("");
    setInput(next);
    setPath(next);
  };
  return (
    <dialog
      ref={dialog}
      id="scan-root-picker"
      aria-labelledby="scan-root-picker-title"
      onCancel={(event) => {
        if (busy) event.preventDefault();
        else close();
      }}
    >
      <h2 id="scan-root-picker-title">Add root directory</h2>
      <p className="muted">
        Choose a folder to discover GitHub clones and worktrees beneath it.
        Discovery makes no Git changes.
      </p>
      <form
        id="scan-root-path-form"
        onSubmit={(event) => {
          event.preventDefault();
          navigate(input.trim());
          if (input.trim() === path) void listing.refetch();
        }}
      >
        <label htmlFor="scan-root-path">Directory path</label>
        <div className="scan-root-path-controls">
          <input
            id="scan-root-path"
            value={input}
            required
            disabled={busy}
            onChange={(event) => setInput(event.target.value)}
            autoComplete="off"
          />
          <button
            type="submit"
            className="secondary"
            aria-busy={busy}
            disabled={busy || !input.trim()}
          >
            Go
          </button>
        </div>
      </form>
      <div className="scan-root-navigation">
        <button
          id="scan-root-home"
          type="button"
          className="secondary"
          aria-busy={busy}
          disabled={busy}
          onClick={() => {
            setPath(null);
            setError("");
            if (path === null) void listing.refetch();
          }}
        >
          Home
        </button>
        <button
          id="scan-root-up"
          type="button"
          className="secondary"
          aria-busy={busy || listing.isFetching}
          disabled={
            busy ||
            !listing.data ||
            listing.data.parent === listing.data.path ||
            listing.isFetching
          }
          onClick={() => navigate(listing.data!.parent)}
        >
          Up one folder
        </button>
      </div>
      {listing.isFetching && <p role="status">Loading folders…</p>}
      {listing.isError && (
        <p role="alert" className="error">
          {listing.error.message}
        </p>
      )}
      {listing.data && !listing.isFetching && !listing.isError && (
        <>
          <p className="scan-root-current">{listing.data.path}</p>
          <ul
            id="scan-root-folders"
            className="scan-root-folders"
            aria-label="Folders"
          >
            {listing.data.children.map((folder) => (
              <li key={folder.path}>
                <button
                  type="button"
                  className="quiet"
                  aria-busy={busy}
                  disabled={busy}
                  onClick={() => navigate(folder.path)}
                >
                  <span className="hero-folder size-4" aria-hidden="true" />
                  {folder.name}
                  <span aria-hidden="true">›</span>
                </button>
              </li>
            ))}
          </ul>
          {listing.data.children.length === 0 && (
            <p role="status">No subfolders. You can choose this folder.</p>
          )}
        </>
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
          id="scan-root-select"
          type="button"
          aria-busy={busy || listing.isFetching}
          disabled={
            busy ||
            !listing.data ||
            listing.isFetching ||
            listing.isError ||
            input !== listing.data.path
          }
          onClick={async () => {
            if (!listing.data || busy) return;
            setBusy(true);
            setError("");
            try {
              await unwrap(
                rpc.addScanRoot({
                  headers: headers(),
                  input: { path: listing.data.path },
                }),
              );
              done();
              close();
            } catch (failure) {
              setError(
                failure instanceof Error
                  ? failure.message
                  : "Could not add scan root",
              );
            } finally {
              setBusy(false);
            }
          }}
        >
          {busy ? "Adding…" : "Choose this folder"}
        </button>
      </div>
    </dialog>
  );
}
