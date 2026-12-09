import React, { useEffect, useRef } from "react";
import Markdown, { type Components } from "react-markdown";
import remarkGfm from "remark-gfm";
import type { Ticket } from "./api";
import { TicketLink } from "./ticket_link";
import { formatDateTime } from "./dates";

// Ticket descriptions come from Linear, so every link leaves the app.
const components: Components = {
  a: ({ href, children }) => (
    <a href={href} target="_blank" rel="noreferrer">
      {children}
    </a>
  ),
  table: ({ children }) => (
    <div className="ticket-description-table">
      <table>{children}</table>
    </div>
  ),
};

export default function TicketDescription({
  ticket,
  busy,
  refresh,
  close,
}: {
  ticket: Ticket;
  busy: boolean;
  refresh: () => void;
  close: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    dialog.current?.showModal();
    return () => dialog.current?.close();
  }, []);
  return (
    <dialog
      ref={dialog}
      id="ticket-description-dialog"
      className="ticket-description-dialog"
      aria-labelledby="ticket-description-title"
      onCancel={(event) => {
        event.preventDefault();
        close();
      }}
    >
      <TicketLink ticket={ticket} />
      <h2 id="ticket-description-title">{ticket.title}</h2>
      <article className="ticket-description-body">
        {ticket.description ? (
          <Markdown remarkPlugins={[remarkGfm]} components={components}>
            {ticket.description}
          </Markdown>
        ) : (
          <p className="muted">This ticket has no description.</p>
        )}
      </article>
      <div className="dialog-footer">
        <small className="muted ticket-description-synced">
          Last checked in Linear:{" "}
          {ticket.syncedAt ? formatDateTime(ticket.syncedAt) : "Never"}
        </small>
        <button
          id="refresh-linear-ticket"
          type="button"
          className="secondary"
          aria-busy={busy}
          disabled={busy}
          onClick={refresh}
        >
          {busy ? "Working…" : "Refresh from Linear"}
        </button>
        <button
          id="close-ticket-description"
          type="button"
          className="close-x"
          autoFocus
          aria-label="Close description"
          title="Close description"
          onClick={close}
        >
          ×
        </button>
      </div>
    </dialog>
  );
}
