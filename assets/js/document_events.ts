import { useEffect, useRef } from "react";
import { Socket } from "phoenix";
import { headers, rpc, unwrap } from "./api";

// What the server announces on the "documents" channel; views fetch the rest.
export type DocumentSaved = {
  documentId: string;
  revisionId: string;
  lockVersion: number;
  newRevision: boolean;
};
export type DocumentEventHandlers = {
  saved?: (event: DocumentSaved) => void;
  created?: (event: { documentId: string }) => void;
  deleted?: (event: { documentId: string }) => void;
  // After a rejoin: news sent while disconnected was missed.
  joined?: () => void;
};

const RETRY_MS = 2_500;
const listeners = new Set<{ current: DocumentEventHandlers }>();
let socket: Socket | undefined;
let retry: number | undefined;
let connecting = false;
// Whether this page has joined before, so a join now may follow missed news.
let joinedBefore = false;

function notify<K extends keyof DocumentEventHandlers>(
  kind: K,
  ...args: Parameters<NonNullable<DocumentEventHandlers[K]>>
) {
  for (const listener of listeners)
    (listener.current[kind] as ((...a: unknown[]) => void) | undefined)?.(
      ...args,
    );
}

function stop() {
  window.clearTimeout(retry);
  retry = undefined;
  const previous = socket;
  socket = undefined;
  previous?.disconnect();
}

// Each connection signs in with a fresh short-lived token, so a dropped
// socket starts over here rather than letting Phoenix reconnect it.
function reconnect() {
  stop();
  if (listeners.size) retry = window.setTimeout(() => void connect(), RETRY_MS);
}

async function connect() {
  if (socket || connecting || !listeners.size) return;
  connecting = true;
  let token: string;
  try {
    token = (await unwrap(
      rpc.documentLiveToken({ headers: headers() }),
    )) as string;
  } catch {
    connecting = false;
    reconnect();
    return;
  }
  connecting = false;
  if (socket || !listeners.size) return;
  const current = new Socket("/document-socket", {
    params: { token },
    reconnectAfterMs: () => 60_000,
  });
  socket = current;
  const failed = () => {
    if (socket === current) reconnect();
  };
  current.onError(failed);
  current.onClose(failed);
  const channel = current.channel("documents", {});
  channel.on("saved", (event: DocumentSaved) => notify("saved", event));
  channel.on("created", (event) => notify("created", event));
  channel.on("deleted", (event) => notify("deleted", event));
  channel.onError(failed);
  current.connect();
  channel
    .join()
    .receive("ok", () => {
      if (joinedBefore) notify("joined");
      joinedBefore = true;
    })
    .receive("error", failed);
}

// Keeps document views in step with saves, starts and deletes made in other
// tabs and browsers, over one socket shared by every view on the page.
export function useDocumentEvents(handlers: DocumentEventHandlers) {
  const ref = useRef(handlers);
  ref.current = handlers;
  useEffect(() => {
    listeners.add(ref);
    void connect();
    return () => {
      listeners.delete(ref);
      if (listeners.size) return;
      stop();
      joinedBefore = false;
    };
  }, []);
}
