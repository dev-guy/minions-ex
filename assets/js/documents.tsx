import {
  documentPath,
  navigate,
  parseDocumentPath,
  useLocationPath,
  type DocumentLocation,
} from "./routes";
import React, { useEffect, useRef, useState } from "react";
import { IconButton } from "./icon_button";
import { createPortal } from "react-dom";
import {
  keepPreviousData,
  useQuery,
  useQueryClient,
} from "@tanstack/react-query";
import Quill, { Delta } from "quill";
import { BlockEmbed } from "quill/blots/block";
import { addDays, parse } from "date-fns";
import { formatDate, formatDateTime } from "./dates";
import { headers, rpc, unwrap } from "./api";
import { ticketUrlPrefix } from "./linear_workspace";
import { ticketUrl } from "./ticket_link";
import { JumpToFilters } from "./jump_to_filters";
import { FilterCountChip } from "./filter_count_chip";
import { RowCount } from "./row_count";
import { useDocumentEvents } from "./document_events";

type Kind = "edit" | "created";
type DocumentType = "note" | "plan";
type DocumentSummary = {
  id: string;
  title: string;
  type: DocumentType;
  insertedAt: string;
};
// The open editor's unsaved edits: `flush` saves them and says whether
// everything is saved; `discard` drops them so nothing more is sent.
type FlushDraft = { flush: () => Promise<boolean>; discard: () => void };
// Lets the workspace hand the mounted editor a newer save from elsewhere.
type EditorHandle = { rebase: (next: Revision) => void };
type NewDocument = {
  type: DocumentType;
  title?: string;
  content?: Record<string, any>;
};
const documentsKey = ["documents"] as const;
const DOCUMENT_FIELDS = ["id", "title", "type", "insertedAt"] as const;
const DOCUMENT_TYPES = ["note", "plan"] as const satisfies DocumentType[];
const TYPE_LABELS: Record<DocumentType, string> = {
  note: "Note",
  plan: "Plan",
};
type RevisionSummary = {
  id: string;
  title: string;
  kind: Kind;
  authorName: string | null;
  insertedAt: string;
  updatedAt: string;
  lockVersion: number;
  authoredByMe: boolean | null;
};
type Revision = RevisionSummary & { content: Record<string, any> };
type Draft = { title: string; content: Record<string, any> };
type SaveStatus = "saved" | "pending" | "saving" | "error" | "conflict";
// The revision auto-save writes to.
type Target = {
  id: string;
  lockVersion: number;
  insertedAt: string;
  updatedAt: string;
  authoredByMe: boolean;
};

// A horizontal line, typed as --- at the start of a line.
class Divider extends BlockEmbed {
  static blotName = "divider";
  static tagName = "hr";
}
Quill.register(Divider);
const BLOCK_FORMATS = ["header", "list", "blockquote", "code-block"];

const FORMATS = [
  "header",
  "bold",
  "italic",
  "underline",
  "strike",
  "list",
  "blockquote",
  "code-block",
  "link",
  "image",
  "divider",
];
const TOOLBAR = [
  [{ header: [1, 2, 3, false] }],
  ["bold", "italic", "underline", "strike"],
  [{ list: "ordered" }, { list: "bullet" }, { list: "check" }],
  ["blockquote", "code-block", "link", "image"],
  ["clean"],
];
const IMAGE_TYPES = ["image/png", "image/jpeg", "image/gif", "image/webp"];
const IMAGE_PATH = "/documents/images/";

// Keeps a pasted image only if it's already one of ours, as a path, and calls
// `dropped` for each other one. An image from elsewhere would be a link to
// another site or a large embedded copy.
function keepOwnImages(delta: Delta, dropped: () => void) {
  const kept = new Delta();
  for (const op of delta.ops) {
    const src = (op.insert as { image?: unknown } | undefined)?.image;
    if (src === undefined) {
      kept.push(op);
      continue;
    }
    const url =
      typeof src === "string" ? new URL(src, window.location.href) : null;
    if (
      url?.origin === window.location.origin &&
      url.pathname.startsWith(IMAGE_PATH)
    )
      kept.insert({ image: url.pathname }, op.attributes);
    else dropped();
  }
  return kept;
}

const leftOutNotice = (count: number) =>
  `${count} ${count === 1 ? "image" : "images"} from another site ${
    count === 1 ? "was" : "were"
  } left out; add ${count === 1 ? "it" : "them"} with the image button.`;

// Deletes an image for good, from every version of its document.
async function deleteDocumentImage(url: string) {
  const response = await fetch(url, { method: "DELETE", headers: headers() });
  if (!response.ok && response.status !== 404) {
    const result = (await response.json().catch(() => ({}))) as {
      error?: string;
    };
    throw new Error(result.error || "Could not delete the image");
  }
}

// Uploads an image into a document and returns the URL to link to.
async function uploadDocumentImage(documentId: string, file: File) {
  const body = new FormData();
  body.append("image", file);
  const response = await fetch(`/documents/${documentId}/images`, {
    method: "POST",
    headers: headers(),
    body,
  });
  const result = (await response.json().catch(() => ({}))) as {
    url?: string;
    error?: string;
  };
  if (!response.ok || !result.url)
    throw new Error(result.error || "Could not upload the image");
  return result.url;
}
const SUMMARY_FIELDS = [
  "id",
  "title",
  "kind",
  "authorName",
  "insertedAt",
  "updatedAt",
  "lockVersion",
  "authoredByMe",
] as const;
const REVISION_FIELDS = [...SUMMARY_FIELDS, "content"] as const;
const HISTORY_PAGE_SIZE = 20;
// "Show at most N edits per hour" choices; each divides the hour evenly.
const PER_HOUR_CHOICES = [1, 2, 4, 6, 12] as const;
const PER_HOUR_KEY = "documents.history.perHour";
type HistoryFilter = { perHour: number | null; from: string; to: string };
const slotLength = (perHour: number) =>
  perHour === 1 ? "hour" : `${60 / perHour} minutes`;
// A day picked in a date input, as the instant this browser's day starts.
const dayStart = (day: string) =>
  parse(day, "yyyy-MM-dd", new Date()).toISOString();
function savedPerHour() {
  try {
    const value = Number(localStorage.getItem(PER_HOUR_KEY));
    return (PER_HOUR_CHOICES as readonly number[]).includes(value)
      ? value
      : null;
  } catch {
    return null;
  }
}
type HistoryPage = {
  results: RevisionSummary[];
  count: number;
  hasMore: boolean;
};
// Room kept under the line being typed, as the editor's scroll-padding in CSS.
const SCROLL_ROOM = 20;
// Space between the top bar and a scrolled-down document page, as in CSS.
const PAGE_GAP = 16;
const AUTOSAVE_DELAY = 1_000;
const AUTOSAVE_MAX_WAIT = 3_000;
// Saves after a version is this old start a new version instead of updating it.
const VERSION_INTERVAL = 30_000;
const TICKET = /\b[A-Z]{2,}-\d+\b/g;
// Web addresses in plain text; trailing punctuation stays outside the link.
const URL_PATTERN = /\bhttps?:\/\/[^\s<>"]*[^\s<>"'.,;:!?)\]}]/g;

const today = () => formatDate(new Date());
const timestamp = (iso: string) => formatDateTime(iso);
const sameDraft = (a: Draft, b: Draft) =>
  a.title === b.title &&
  JSON.stringify(a.content) === JSON.stringify(b.content);
const message = (failure: unknown, fallback: string) =>
  failure instanceof Error ? failure.message : fallback;

const toTarget = ({
  id,
  lockVersion,
  insertedAt,
  updatedAt,
  authoredByMe,
}: Revision): Target => ({
  id,
  lockVersion,
  insertedAt,
  updatedAt,
  authoredByMe: !!authoredByMe,
});

// `previous` is the current revision this one builds on; the server rejects
// the create if someone has saved since.
async function createRevision(
  documentId: string,
  draft: Draft,
  previous: Target,
  keepalive = false,
) {
  return (await unwrap(
    rpc.createDocumentRevision({
      headers: headers(),
      input: {
        ...draft,
        documentId,
        previousId: previous.id,
        previousLockVersion: previous.lockVersion,
      },
      fields: [...REVISION_FIELDS],
      fetchOptions: { keepalive },
    }),
  )) as Revision;
}

// Links ticket IDs like CORE-1234 to Linear, and unlinks IDs edited since.
// Skips the ID the cursor touches, so typing one isn't interrupted.
// Returns whether anything changed.
function linkTickets(quill: Quill, caret: number | null = null) {
  const prefix = ticketUrlPrefix();
  if (!prefix) return false;
  const touches = (start: number, end: number) =>
    caret != null && caret >= start && caret <= end;
  let changed = false;
  let index = 0;
  for (const op of quill.getContents().ops) {
    const text = typeof op.insert === "string" ? op.insert : " ";
    const link = op.attributes?.link;
    if (
      typeof link === "string" &&
      link.startsWith(prefix) &&
      /^[A-Z]{2,}-/.test(text) &&
      text !== decodeURIComponent(link.slice(prefix.length)) &&
      !touches(index, index + text.length)
    ) {
      quill.formatText(index, text.length, "link", false, "silent");
      changed = true;
    }
    index += text.length;
  }
  const text = quill.getText();
  // IDs inside a web address, like a Linear URL's, stay part of its link.
  const urls = [...text.matchAll(URL_PATTERN)].map(
    (url) => [url.index, url.index + url[0].length] as const,
  );
  for (const match of text.matchAll(TICKET)) {
    const url = ticketUrl({ identifier: match[0] });
    const end = match.index + match[0].length;
    if (urls.some(([start, stop]) => match.index >= start && end <= stop))
      continue;
    if (
      quill.getFormat(match.index, match[0].length).link !== url &&
      !touches(match.index, end)
    ) {
      quill.formatText(match.index, match[0].length, "link", url, "silent");
      changed = true;
    }
  }
  return changed;
}

// Links bare web addresses, skipping the one the cursor touches so typing one
// isn't interrupted. Returns whether anything changed.
function linkUrls(quill: Quill, caret: number | null = null) {
  let changed = false;
  for (const match of quill.getText().matchAll(URL_PATTERN)) {
    const end = match.index + match[0].length;
    if (caret != null && caret >= match.index && caret <= end) continue;
    if (quill.getFormat(match.index, match[0].length).link) continue;
    quill.formatText(match.index, match[0].length, "link", match[0], "silent");
    changed = true;
  }
  return changed;
}

// Links the web addresses in pasted plain text.
function linkPastedUrls(_node: Node, delta: Delta) {
  const linked = new Delta();
  for (const op of delta.ops) {
    if (typeof op.insert !== "string" || op.attributes?.link) {
      linked.push(op);
      continue;
    }
    let last = 0;
    for (const match of op.insert.matchAll(URL_PATTERN)) {
      if (match.index > last)
        linked.insert(op.insert.slice(last, match.index), op.attributes);
      linked.insert(match[0], { ...op.attributes, link: match[0] });
      last = match.index + match[0].length;
    }
    if (last < op.insert.length)
      linked.insert(op.insert.slice(last), op.attributes);
  }
  return linked;
}

// Ticket links in the editor, with the identifier each points to.
function ticketAnchors(root: HTMLElement) {
  const prefix = ticketUrlPrefix();
  if (!prefix) return [];
  return [
    ...root.querySelectorAll<HTMLAnchorElement>(`a[href^="${prefix}"]`),
  ].map(
    (anchor) =>
      [
        anchor,
        // Linear URLs may add a title slug, query or fragment after the ID.
        decodeURIComponent(
          anchor.getAttribute("href")!.slice(prefix.length).split(/[/?#]/)[0],
        ),
      ] as const,
  );
}

// Labels each ticket link "ID: Title" for the hover tooltip.
function showTicketTitles(root: HTMLElement, titles: Record<string, string>) {
  for (const [anchor, identifier] of ticketAnchors(root)) {
    const title = titles[identifier];
    const label = title && `${identifier}: ${title}`;
    if (label && anchor.dataset.tooltip !== label) {
      anchor.dataset.tooltip = label;
      anchor.setAttribute("aria-description", title);
    }
  }
}

const PULL_REQUEST_URL =
  /^https:\/\/github\.com\/([\w.-]+)\/([\w.-]+)\/pull\/(\d+)(?:[/?#].*)?$/;

// GitHub PR links in the editor, with the PR's own URL (without a trailing
// /files, query or fragment) and its "repo#N" name.
function pullRequestAnchors(root: HTMLElement) {
  return [
    ...root.querySelectorAll<HTMLAnchorElement>(
      'a[href^="https://github.com/"]',
    ),
  ].flatMap((anchor) => {
    const match = anchor.getAttribute("href")!.match(PULL_REQUEST_URL);
    if (!match) return [];
    const [, owner, repo, number] = match;
    return [
      [
        anchor,
        `https://github.com/${owner}/${repo}/pull/${number}`,
        `${repo}#${number}`,
      ] as const,
    ];
  });
}

// Labels each PR link "repo#N: Title" for the hover tooltip.
function showPullRequestTitles(
  root: HTMLElement,
  titles: Record<string, string>,
) {
  for (const [anchor, url, name] of pullRequestAnchors(root)) {
    const title = titles[url];
    const label = title && `${name}: ${title}`;
    if (label && anchor.dataset.tooltip !== label) {
      anchor.dataset.tooltip = label;
      anchor.setAttribute("aria-description", title);
    }
  }
}

type LinkTooltip = { text: string; left: number; top: number };

export function DocumentsView() {
  const cache = useQueryClient();
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [titleFilter, setTitleFilter] = useState("");
  const [typeFilter, setTypeFilter] = useState<DocumentType | "all">("all");
  const [sort, setSort] = useState<"newest" | "alphabetical">("newest");
  const [changing, setChanging] = useState(false);
  const [error, setError] = useState("");
  const flushEditor = useRef<FlushDraft | null>(null);

  const documents = useQuery({
    queryKey: documentsKey,
    queryFn: () =>
      unwrap(
        rpc.listDocuments({ headers: headers(), fields: [...DOCUMENT_FIELDS] }),
      ) as Promise<DocumentSummary[]>,
  });
  const rows = documents.data ?? [];
  const ordered =
    sort === "newest"
      ? rows
      : [...rows].sort((first, second) =>
          first.title.localeCompare(second.title, undefined, {
            sensitivity: "base",
          }),
        );
  const active = rows.find((row) => row.id === selectedId) ?? ordered[0];
  const search = titleFilter.trim().toLocaleLowerCase();
  const matchingDocuments = ordered.filter(
    (row) =>
      (typeFilter === "all" || row.type === typeFilter) &&
      row.title.toLocaleLowerCase().includes(search),
  );
  const activeMatches = matchingDocuments.some((row) => row.id === active?.id);
  const activeId = active?.id;
  useEffect(() => {
    if (activeId) setSelectedId((id) => id ?? activeId);
  }, [activeId]);
  // The path names the open document. A link, Back or Forward to another
  // document opens it as a click would, asking first about unsaved edits.
  const here = useLocationPath();
  const linkedId = parseDocumentPath(here.path)?.documentId;
  useEffect(() => {
    if (linkedId && linkedId !== selectedId)
      void openDocument({ id: linkedId });
  }, [here]);
  // Opening a document records it in the path; a document that is gone, or
  // the first one shown, replaces the path instead of adding to history.
  useEffect(() => {
    if (!activeId || !documents.isSuccess || linkedId === activeId) return;
    const linkedExists = rows.some((row) => row.id === linkedId);
    navigate(documentPath({ documentId: activeId }), {
      replace: !linkedId || !linkedExists,
    });
  }, [activeId, documents.isSuccess]);
  // The document this tab is deleting, whose news is expected.
  const deletingId = useRef<string | null>(null);
  const refreshList = () =>
    void cache.invalidateQueries({ queryKey: documentsKey });
  useDocumentEvents({
    saved: refreshList,
    created: refreshList,
    joined: refreshList,
    deleted: ({ documentId: id }) => {
      if (id === active?.id && deletingId.current !== id)
        setError(
          `The ${TYPE_LABELS[active.type].toLowerCase()} you had open was deleted.`,
        );
      cache.setQueryData<DocumentSummary[]>(documentsKey, (documents) =>
        documents?.filter((row) => row.id !== id),
      );
      setSelectedId((selected) => (selected === id ? null : selected));
      refreshList();
    },
  });

  // Where to go once the user decides about edits that couldn't be saved.
  const [unsavedChoice, setUnsavedChoice] = useState<
    { id: string } | NewDocument | null
  >(null);

  async function openDocument(
    choice: { id: string } | NewDocument,
    discard = false,
  ) {
    setChanging(true);
    setError("");
    try {
      if (discard) flushEditor.current?.discard();
      else if (flushEditor.current && !(await flushEditor.current.flush())) {
        setUnsavedChoice(choice);
        return;
      }

      if ("id" in choice) {
        setSelectedId(choice.id);
        return;
      }

      const created = (await unwrap(
        rpc.startDocument({
          headers: headers(),
          input: {
            title: choice.title ?? `Untitled ${choice.type}`,
            type: choice.type,
            ...(choice.content && { content: choice.content }),
          },
          fields: [...DOCUMENT_FIELDS],
        }),
      )) as DocumentSummary;
      await cache.cancelQueries({ queryKey: documentsKey });
      cache.setQueryData<DocumentSummary[]>(documentsKey, (documents) => [
        created,
        ...(documents ?? []),
      ]);
      setSelectedId(created.id);
      setTitleFilter("");
      setTypeFilter((filter) => (filter === "all" ? filter : created.type));
      void cache.invalidateQueries({ queryKey: documentsKey });
    } catch (failure) {
      setError(message(failure, "Could not create the document"));
    } finally {
      setChanging(false);
    }
  }

  async function deleteDocument(id: string) {
    setError("");
    deletingId.current = id;
    try {
      await unwrap(rpc.deleteDocument({ headers: headers(), identity: id }));
      flushEditor.current = null;
      await cache.cancelQueries({ queryKey: documentsKey });
      cache.setQueryData<DocumentSummary[]>(documentsKey, (documents) =>
        documents?.filter((row) => row.id !== id),
      );
      cache.removeQueries({ queryKey: ["document-revisions", id] });
      cache.removeQueries({ queryKey: ["document-revision", id] });
      setSelectedId(null);
      void cache.invalidateQueries({ queryKey: documentsKey });
    } catch (failure) {
      throw new Error(message(failure, "Could not delete the document"));
    }
  }

  return (
    <div className="documents">
      <section className="panel document-picker" aria-label="Documents">
        <div className="toolbar toolbar-start document-picker-toolbar">
          <h2 id="documents-heading">
            <RowCount
              shown={matchingDocuments.length}
              total={rows.length}
              filtering={typeFilter !== "all" || !!search}
              noun="document"
            />
          </h2>
          <FilterCountChip
            id="clear-document-filters"
            count={[typeFilter !== "all", search].filter(Boolean).length}
            clearLabel="Clear filters"
            onClear={() => {
              setTypeFilter("all");
              setTitleFilter("");
            }}
          />
        </div>
        <div className="document-picker-controls">
          <label>
            Type
            <select
              id="document-type-filter"
              value={typeFilter}
              onChange={(event) =>
                setTypeFilter(event.target.value as DocumentType | "all")
              }
            >
              <option value="all">All types</option>
              {DOCUMENT_TYPES.map((type) => (
                <option key={type} value={type}>
                  {TYPE_LABELS[type]}s
                </option>
              ))}
            </select>
          </label>
          <label>
            Filter by title
            <input
              id="document-title-filter"
              type="search"
              value={titleFilter}
              onChange={(event) => setTitleFilter(event.target.value)}
            />
          </label>
          <label className="document-select-field">
            Document
            <select
              id="document-select"
              value={activeMatches ? active?.id : ""}
              disabled={changing || !matchingDocuments.length}
              onChange={(event) =>
                void openDocument({ id: event.target.value })
              }
            >
              {!activeMatches && (
                <option value="" disabled>
                  {documents.isPending
                    ? "Loading documents…"
                    : !rows.length
                      ? "No documents yet"
                      : matchingDocuments.length
                        ? "Choose a matching document"
                        : "No matching documents"}
                </option>
              )}
              {matchingDocuments.map((row) => (
                <option key={row.id} value={row.id}>
                  {row.title} · {TYPE_LABELS[row.type]} ·{" "}
                  {timestamp(row.insertedAt)}
                </option>
              ))}
            </select>
          </label>
          <label>
            Sort by
            <select
              id="document-sort"
              value={sort}
              disabled={changing}
              onChange={(event) => {
                setSort(
                  event.target.value === "alphabetical"
                    ? "alphabetical"
                    : "newest",
                );
              }}
            >
              <option value="newest">Newest created</option>
              <option value="alphabetical">Alphabetical</option>
            </select>
          </label>
          <div className="document-new">
            {DOCUMENT_TYPES.map((type) => (
              <button
                key={type}
                id={`document-new-${type}`}
                type="button"
                disabled={changing || documents.isPending}
                aria-busy={changing}
                onClick={() => void openDocument({ type })}
              >
                New {type}
              </button>
            ))}
          </div>
        </div>
        {error && <p role="alert">{error}</p>}
        {unsavedChoice && active && (
          <UnsavedEditsDialog
            title={active.title}
            type={active.type}
            onDiscard={() => {
              const choice = unsavedChoice;
              setUnsavedChoice(null);
              void openDocument(choice, true);
            }}
            onClose={() => {
              setUnsavedChoice(null);
              // Staying keeps this document, so the path names it again.
              if (activeId)
                navigate(documentPath({ documentId: activeId }), {
                  replace: true,
                });
            }}
          />
        )}
        {documents.isError && (
          <p role="alert">
            Could not load documents.{" "}
            <button
              type="button"
              className="quiet small"
              onClick={() => void documents.refetch()}
            >
              Retry
            </button>
          </p>
        )}
      </section>
      <JumpToFilters id="documents-jump-to-filters" scope=".documents" />
      {documents.isPending && <p role="status">Loading documents…</p>}
      {active && (
        <div inert={changing}>
          <DocumentWorkspace
            key={active.id}
            documentId={active.id}
            type={active.type}
            flushEditor={flushEditor}
            onCopy={(copy) => openDocument({ type: active.type, ...copy })}
            onDelete={() => deleteDocument(active.id)}
          />
        </div>
      )}
    </div>
  );
}

function DocumentWorkspace({
  documentId,
  type,
  flushEditor,
  onCopy,
  onDelete,
}: {
  documentId: string;
  type: DocumentType;
  flushEditor: React.RefObject<FlushDraft | null>;
  onCopy: (copy: Draft) => Promise<void>;
  onDelete: () => Promise<void>;
}) {
  const cache = useQueryClient();
  // The version shown and full page come from the document's path.
  const here = useLocationPath();
  const linked = parseDocumentPath(here.path);
  const own = linked?.documentId === documentId;
  const selectedId = own ? (linked.versionId ?? null) : null;
  const fullPage = own && !!linked.full;
  const go = (change: DocumentLocation, replace = false) =>
    navigate(
      documentPath({
        documentId,
        full: fullPage,
        versionId: selectedId ?? undefined,
        ...change,
      }),
      { replace },
    );
  const setSelectedId = (versionId: string | null, replace = false) =>
    go({ versionId: versionId ?? undefined }, replace);
  const setFullPage = (full: boolean) => go({ full });
  // Remounting the editor loads the current revision again.
  const [editSession, setEditSession] = useState(0);
  const [restoring, setRestoring] = useState(false);
  const [reloading, setReloading] = useState(false);
  const [reloadError, setReloadError] = useState("");
  const [error, setError] = useState("");
  // The editor and history fill the window, above the rest of the app.
  useEffect(() => {
    if (!fullPage) return;
    const overflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    // Esc leaves full page, unless a dialog or menu used it first.
    const leave = (event: KeyboardEvent) => {
      if (
        event.key === "Escape" &&
        !event.defaultPrevented &&
        !document.querySelector("dialog[open]")
      )
        setFullPage(false);
    };
    window.addEventListener("keydown", leave);
    return () => {
      document.body.style.overflow = overflow;
      window.removeEventListener("keydown", leave);
    };
  }, [fullPage, selectedId]);

  const [offset, setOffset] = useState(0);
  const [filter, setFilter] = useState<HistoryFilter>(() => ({
    perHour: savedPerHour(),
    from: "",
    to: "",
  }));
  const filtered = !!(filter.perHour || filter.from || filter.to);
  const changeFilter = (change: Partial<HistoryFilter>) => {
    const next = { ...filter, ...change };
    // A range picked backwards still means the days between them.
    if (next.from && next.to && next.from > next.to)
      [next.from, next.to] = [next.to, next.from];
    setFilter(next);
    setOffset(0);
    if ("perHour" in change)
      try {
        if (next.perHour) localStorage.setItem(PER_HOUR_KEY, `${next.perHour}`);
        else localStorage.removeItem(PER_HOUR_KEY);
      } catch {
        // The choice just isn't remembered.
      }
  };
  const pageKey = ["document-revisions", documentId, "page"] as const;
  const latestKey = ["document-revisions", documentId, "latest"] as const;
  const revisionKey = (id: string | null | undefined) => [
    "document-revision",
    documentId,
    id,
  ];
  const listHistory = (
    limit: number,
    offset: number,
    { perHour, from, to }: HistoryFilter = { perHour: null, from: "", to: "" },
  ) =>
    unwrap(
      rpc.listDocumentRevisions({
        headers: headers(),
        fields: [...SUMMARY_FIELDS],
        input: {
          documentId,
          perHour,
          utcOffsetMinutes: new Date().getTimezoneOffset(),
          from: from ? dayStart(from) : null,
          // Through the end of the picked day.
          to: to ? addDays(new Date(dayStart(to)), 1).toISOString() : null,
        },
        page: { limit, offset, count: true },
      }),
    ) as Promise<HistoryPage>;
  const history = useQuery({
    queryKey: [...pageKey, offset, filter],
    queryFn: () => listHistory(HISTORY_PAGE_SIZE, offset, filter),
    placeholderData: keepPreviousData,
  });
  // Every version, however the list is filtered.
  const total = useQuery({
    queryKey: [...pageKey, "total"],
    queryFn: async () => (await listHistory(1, 0)).count,
  });
  // The current revision, whichever history page is showing.
  const latestSummary = useQuery({
    queryKey: latestKey,
    queryFn: async () => (await listHistory(1, 0)).results[0] ?? null,
  });
  const latestId = latestSummary.data?.id ?? null;
  const pastId = selectedId && selectedId !== latestId ? selectedId : null;
  const fetchRevision = (id: string | null) => ({
    queryKey: revisionKey(id),
    enabled: !!id,
    staleTime: Infinity,
    queryFn: () =>
      unwrap(
        rpc.getDocumentRevision({
          headers: headers(),
          getBy: { id: id! },
          fields: [...REVISION_FIELDS],
        }),
      ) as Promise<Revision | null>,
  });
  // Keeps the editor mounted when someone else's save becomes the latest.
  const latest = useQuery({
    ...fetchRevision(latestId),
    placeholderData: keepPreviousData,
  });
  const past = useQuery(fetchRevision(pastId));
  const editor = useRef<EditorHandle | null>(null);

  // Fetches the current revision and history again, after news of a save.
  const refreshLatest = async () => {
    try {
      const { data: summary } = await latestSummary.refetch({
        throwOnError: true,
      });
      if (summary)
        await cache.fetchQuery({ ...fetchRevision(summary.id), staleTime: 0 });
    } catch {
      // The next save or rejoin tries again; the editor keeps working.
    }
    void cache.invalidateQueries({ queryKey: pageKey });
  };
  useDocumentEvents({
    saved: (event) => {
      if (event.documentId !== documentId) return;
      const latest = cache.getQueryData<RevisionSummary | null>(latestKey);
      // This tab's own saves are already in place.
      if (
        latest?.id === event.revisionId &&
        latest.lockVersion >= event.lockVersion
      )
        return;
      void refreshLatest();
    },
    joined: () => void refreshLatest(),
  });
  // A newer save from another tab or person goes into the open editor.
  useEffect(() => {
    if (latest.data) editor.current?.rebase(latest.data);
  }, [latest.data]);

  const remember = (saved: Revision, created: boolean) => {
    cache.setQueryData(revisionKey(saved.id), saved);
    cache.setQueryData(latestKey, saved);
    cache.setQueryData<DocumentSummary[]>(documentsKey, (documents) =>
      documents?.map((row) =>
        row.id === documentId ? { ...row, title: saved.title } : row,
      ),
    );
    if (created) {
      // A new version shifts every page, so fetch them again.
      void cache.invalidateQueries({ queryKey: pageKey });
    } else {
      // The version count shares the pages' key prefix; it holds a number.
      cache.setQueriesData<HistoryPage | number>(
        { queryKey: pageKey },
        (page) =>
          typeof page === "object"
            ? {
                ...page,
                results: page.results.map((row) =>
                  row.id === saved.id ? saved : row,
                ),
              }
            : page,
      );
    }
  };

  const reload = async () => {
    setReloadError("");
    setReloading(true);
    try {
      const { data: summary } = await latestSummary.refetch({
        throwOnError: true,
      });
      if (summary) {
        await cache.fetchQuery({ ...fetchRevision(summary.id), staleTime: 0 });
      }
      await cache.invalidateQueries(
        { queryKey: pageKey },
        { throwOnError: true },
      );
      setSelectedId(null, true);
      setEditSession((session) => session + 1);
    } catch (failure) {
      setReloadError(message(failure, `Could not reload the ${type}`));
    } finally {
      setReloading(false);
    }
  };

  const restore = async (revision: Revision) => {
    setRestoring(true);
    setError("");
    try {
      if (flushEditor.current && !(await flushEditor.current.flush())) {
        setError("Save or reload your edits before restoring a version.");
        return;
      }
      const latest = cache.getQueryData<RevisionSummary | null>(latestKey);
      const current = cache.getQueryData<Revision>(revisionKey(latest?.id));
      if (!current) throw new Error("Could not load the current version.");
      const draft = { title: revision.title, content: revision.content };
      if (!sameDraft(draft, current))
        remember(
          await createRevision(documentId, draft, toTarget(current)),
          true,
        );
      setSelectedId(null, true);
      setEditSession((session) => session + 1);
    } catch (failure) {
      setError(message(failure, "Could not restore this version"));
    } finally {
      setRestoring(false);
    }
  };

  if (
    reloading ||
    history.isPending ||
    latestSummary.isPending ||
    (latestId && latest.isPending)
  )
    return <p role="status">Loading {type}…</p>;
  if (reloadError || history.isError || latestSummary.isError || latest.isError)
    return (
      <div role="alert">
        {reloadError || `Could not load the ${type}.`}{" "}
        <button type="button" onClick={() => void reload()}>
          Retry
        </button>
      </div>
    );

  if (!latest.data)
    return <p role="alert">This {type} has no saved version.</p>;

  const shown = pastId ? past.data : null;

  return (
    <div
      id="document-page"
      className={`document-page${fullPage ? " document-page-full" : ""}`}
    >
      <section className="panel document-main" aria-label={TYPE_LABELS[type]}>
        <div className="document-full-page-toggle">
          {fullPage ? (
            <IconButton
              id="document-full-page"
              icon="hero-arrows-pointing-in"
              label="Exit full page"
              tooltip="Exit full page (Esc)"
              onClick={() => setFullPage(false)}
            />
          ) : (
            <IconButton
              id="document-full-page"
              icon="hero-arrows-pointing-out"
              label="Full page"
              tooltip={`Show the ${type} and its history in the whole window`}
              onClick={() => setFullPage(true)}
            />
          )}
        </div>
        {pastId && (
          <>
            {past.isError ? (
              <div role="alert">
                Could not load this version.{" "}
                <button onClick={() => void past.refetch()}>Retry</button>
              </div>
            ) : !shown ? (
              <p role="status">Loading version…</p>
            ) : (
              <>
                <header className="document-header">
                  <div className="document-title-row">
                    <h2 id="document-heading">{shown.title}</h2>
                    <TypeChip type={type} />
                  </div>
                  <button
                    id="document-restore"
                    type="button"
                    disabled={restoring}
                    aria-busy={restoring}
                    title={`Make a copy of this version the current ${type}`}
                    onClick={() => void restore(shown)}
                  >
                    {restoring ? "Restoring…" : "Restore this version"}
                  </button>
                </header>
                <p className="document-past-notice" role="note">
                  You're viewing an earlier version.{" "}
                  <button
                    type="button"
                    className="quiet small"
                    onClick={() => setSelectedId(null)}
                  >
                    Back to current
                  </button>
                </p>
                <RichText
                  key={shown.id}
                  id="document-content"
                  initial={shown.content}
                  readOnly
                  label={shown.title}
                />
                {error && <p role="alert">{error}</p>}
              </>
            )}
          </>
        )}
        {/* Stays mounted under an earlier version so pending edits keep saving. */}
        <div hidden={!!pastId}>
          <DocumentEditor
            key={editSession}
            documentId={documentId}
            type={type}
            source={latest.data}
            onSaved={remember}
            onReload={reload}
            onCopy={onCopy}
            onDelete={onDelete}
            hasHistory={(total.data ?? history.data.count) > 1}
            registerFlush={(flush) => (flushEditor.current = flush)}
            registerEditor={(handle) => (editor.current = handle)}
            onStale={() => void refreshLatest()}
          />
        </div>
      </section>
      <aside
        className="panel document-history"
        aria-labelledby="document-history-heading"
      >
        <h2 id="document-history-heading">History</h2>
        <div id="document-history-filters" className="document-history-filters">
          <label className="document-history-thin">
            Show
            <select
              id="document-history-per-hour"
              value={filter.perHour ?? ""}
              onChange={(event) =>
                changeFilter({
                  perHour: event.target.value
                    ? Number(event.target.value)
                    : null,
                })
              }
            >
              <option value="">Every version</option>
              {PER_HOUR_CHOICES.map((count) => (
                <option key={count} value={count}>
                  At most {count} per hour
                </option>
              ))}
            </select>
          </label>
          <label>
            From
            <input
              id="document-history-from"
              type="date"
              value={filter.from}
              max={filter.to || undefined}
              onChange={(event) => changeFilter({ from: event.target.value })}
            />
          </label>
          <label>
            To
            <input
              id="document-history-to"
              type="date"
              value={filter.to}
              min={filter.from || undefined}
              onChange={(event) => changeFilter({ to: event.target.value })}
            />
          </label>
          {filtered && (
            <p
              id="document-history-filter-summary"
              className="document-history-filter-summary"
              aria-live="polite"
            >
              {filter.perHour && (
                <>
                  The last version of each {slotLength(filter.perHour)}, plus
                  the first.{" "}
                </>
              )}
              {total.data !== undefined && (
                <>
                  {history.data.count} of {total.data}{" "}
                  {total.data === 1 ? "version" : "versions"}.{" "}
                </>
              )}
              <button
                id="document-history-clear-filters"
                type="button"
                className="quiet small"
                onClick={() =>
                  changeFilter({ perHour: null, from: "", to: "" })
                }
              >
                Show all
              </button>
            </p>
          )}
        </div>
        {history.data.count === 0 ? (
          <p className="muted">
            {filtered
              ? "No versions match these filters."
              : "Saved versions appear here."}
          </p>
        ) : (
          <ol id="document-history-list">
            {history.data.results.map((row) => (
              <li
                key={row.id}
                className={row.kind === "created" ? "document-history-new" : ""}
              >
                <button
                  id={`document-revision-${row.id}`}
                  type="button"
                  aria-current={
                    row.id === (pastId ?? latestId) ? "true" : undefined
                  }
                  onClick={() =>
                    setSelectedId(row.id === latestId ? null : row.id)
                  }
                >
                  <span className="document-history-title">{row.title}</span>
                  <span className="document-history-meta">
                    <KindBadge kind={row.kind} />
                    {timestamp(row.updatedAt)}
                  </span>
                  <span className="document-history-author">
                    {row.authorName ?? "Unknown"}
                  </span>
                </button>
              </li>
            ))}
          </ol>
        )}
        {history.data.count > HISTORY_PAGE_SIZE && (
          <nav
            className="document-history-pages"
            aria-label="History pagination"
          >
            <button
              id="document-history-previous"
              type="button"
              className="secondary small"
              aria-busy={history.isFetching}
              disabled={offset === 0 || history.isFetching}
              onClick={() => setOffset(Math.max(0, offset - HISTORY_PAGE_SIZE))}
            >
              Previous
            </button>
            <span aria-live="polite">
              {history.isFetching
                ? "Loading…"
                : `${offset + 1}–${offset + history.data.results.length} of ${history.data.count}`}
            </span>
            <button
              id="document-history-next"
              type="button"
              className="secondary small"
              aria-busy={history.isFetching}
              disabled={!history.data.hasMore || history.isFetching}
              onClick={() => setOffset(offset + HISTORY_PAGE_SIZE)}
            >
              Next
            </button>
          </nav>
        )}
      </aside>
    </div>
  );
}

function TypeChip({ type }: { type: DocumentType }) {
  return (
    <span className={`document-type document-type-${type}`}>
      {TYPE_LABELS[type]}
    </span>
  );
}

function KindBadge({ kind }: { kind: Kind }) {
  return (
    <span className={`document-kind document-kind-${kind}`}>
      {kind === "created" ? "Created" : "Edit"}
    </span>
  );
}

function DocumentEditor({
  documentId,
  type,
  source,
  onSaved,
  onReload,
  onCopy,
  onDelete,
  hasHistory,
  registerFlush,
  registerEditor,
  onStale,
}: {
  documentId: string;
  type: DocumentType;
  source: Revision;
  onSaved: (revision: Revision, created: boolean) => void;
  onReload: () => void;
  onCopy: (copy: Draft) => Promise<void>;
  onDelete: () => Promise<void>;
  // Whether earlier versions exist, which keep the old title after a rename.
  hasHistory: boolean;
  registerFlush: (flush: FlushDraft | null) => void;
  registerEditor: (editor: EditorHandle | null) => void;
  // A save was refused because someone saved first; fetch theirs to rebase on.
  onStale: () => void;
}) {
  // Saves move the parent to the new revision; this editor keeps its origin.
  const [initial] = useState(() => ({
    title: source.title,
    content: source.content,
  }));
  const [draft, setDraft] = useState<Draft>(initial);
  const [status, setStatus] = useState<SaveStatus>("saved");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  // Edits clear `notice`; this one stays up a while on its own.
  const [imageNotice, setImageNotice] = useState("");
  useEffect(() => {
    if (!imageNotice) return;
    const timer = window.setTimeout(() => setImageNotice(""), 15_000);
    return () => window.clearTimeout(timer);
  }, [imageNotice]);
  // The title typed before the rename was confirmed; once confirmed, stays so.
  const [pendingTitle, setPendingTitle] = useState<string | null>(null);
  const [renameConfirmed, setRenameConfirmed] = useState(false);
  const titleInput = useRef<HTMLInputElement>(null);
  const [confirmingDelete, setConfirmingDelete] = useState(false);
  const [deleting, setDeleting] = useState(false);
  // Once deleted, unsaved edits have nowhere to go.
  const deleted = useRef(false);

  // Timers and the save queue read these refs, never stale render state.
  const draftRef = useRef(draft);
  const savedRef = useRef(initial);
  // Auto-save updates this revision or uses it as the base for a new version.
  const target = useRef(toTarget(source));
  // Browser clock minus server clock, so version age uses server time.
  const serverOffset = useRef(0);
  const queue = useRef<Promise<void>>(Promise.resolve());
  const debounceTimer = useRef<number | undefined>(undefined);
  const maxWaitTimer = useRef<number | undefined>(undefined);
  const conflicted = useRef(false);
  const failed = useRef(false);
  // The user chose to leave without these edits; nothing more is sent.
  const discarded = useRef(false);
  // After Save version, the next save starts a new version; the button stays
  // off until there's something new to keep.
  const versionClosed = useRef(false);
  const [checkpointed, setCheckpointed] = useState(false);
  const onSavedRef = useRef(onSaved);
  onSavedRef.current = onSaved;
  const onStaleRef = useRef(onStale);
  onStaleRef.current = onStale;
  const quill = useRef<Quill | null>(null);

  const clearTimers = () => {
    window.clearTimeout(debounceTimer.current);
    window.clearTimeout(maxWaitTimer.current);
    debounceTimer.current = maxWaitTimer.current = undefined;
  };

  // `newVersion` skips updating the current version in place.
  const persist = (keepalive = false, newVersion = versionClosed.current) => {
    clearTimers();
    queue.current = queue.current.then(async () => {
      const sending = draftRef.current;
      if (
        deleted.current ||
        discarded.current ||
        conflicted.current ||
        sameDraft(sending, savedRef.current)
      )
        return;
      failed.current = false;
      if (!sending.title.trim()) {
        failed.current = true;
        setStatus("error");
        setError("Enter a title to save.");
        return;
      }
      setStatus("saving");
      setError("");
      try {
        const current = target.current;
        const serverNow = Date.now() - serverOffset.current;
        // Someone else's version, or one over 30 seconds old, starts a new one.
        const inPlace =
          !newVersion &&
          current.authoredByMe &&
          serverNow - Date.parse(current.insertedAt) <= VERSION_INTERVAL;
        const saved = inPlace
          ? ((await unwrap(
              rpc.autosaveDocumentRevision({
                headers: headers(),
                identity: current.id,
                input: { ...sending, lockVersion: current.lockVersion },
                fields: [...REVISION_FIELDS],
                fetchOptions: { keepalive },
              }),
            )) as Revision)
          : await createRevision(documentId, sending, current, keepalive);
        serverOffset.current = Date.now() - Date.parse(saved.updatedAt);
        target.current = toTarget(saved);
        if (!inPlace) versionClosed.current = false;
        savedRef.current = sending;
        onSavedRef.current(saved, !inPlace);
        if (sameDraft(draftRef.current, sending)) setStatus("saved");
        else {
          // Edited while sending, perhaps back to the text saved before.
          setStatus("pending");
          debounceTimer.current ??= window.setTimeout(persist, AUTOSAVE_DELAY);
        }
      } catch (failure) {
        failed.current = true;
        const text = message(failure, `Could not save the ${type}`);
        conflicted.current =
          /changed by someone else|another person's version/.test(text);
        setStatus(conflicted.current ? "conflict" : "error");
        setError(text);
        if (conflicted.current) onStaleRef.current();
      }
    });
    return queue.current;
  };

  // Moves the editor onto `next`, a save made elsewhere, keeping any edits
  // made here: both sides' changes since the last shared save are merged
  // as Quill deltas, with this tab's own winning where they overlap.
  const rebase = (next: Revision) => {
    queue.current = queue.current.then(() => {
      const editor = quill.current;
      const current = target.current;
      if (deleted.current || !editor) return;
      if (
        current.id === next.id
          ? current.lockVersion >= next.lockVersion
          : Date.parse(current.updatedAt) >= Date.parse(next.updatedAt)
      )
        return;
      const base = new Delta(savedRef.current.content.ops ?? []);
      const theirs = base.diff(new Delta(next.content.ops ?? []));
      const ours = base.diff(editor.getContents());
      // Quill keeps the selection in place across the change.
      editor.updateContents(ours.transform(theirs, true), "silent");
      const content = JSON.parse(JSON.stringify(editor.getContents()));
      const mine = draftRef.current.title !== savedRef.current.title;
      target.current = toTarget(next);
      savedRef.current = {
        title: next.title,
        // Quill's own form when nothing here differs, so it isn't saved again.
        content: ours.ops.length ? next.content : content,
      };
      conflicted.current = false;
      failed.current = false;
      setError("");
      update({ title: mine ? draftRef.current.title : next.title, content });
      if (sameDraft(draftRef.current, savedRef.current)) setStatus("saved");
    });
  };

  const update = (next: Draft) => {
    draftRef.current = next;
    setDraft(next);
    setNotice("");
    // Edits undone back to the saved text leave nothing to send. A save
    // already sending reschedules itself when it lands.
    if (sameDraft(next, savedRef.current)) {
      clearTimers();
      setStatus((status) => (status === "pending" ? "saved" : status));
      return;
    }
    setCheckpointed(false);
    setStatus("pending");
    window.clearTimeout(debounceTimer.current);
    debounceTimer.current = window.setTimeout(persist, AUTOSAVE_DELAY);
    // Keep typing from postponing the save forever.
    maxWaitTimer.current ??= window.setTimeout(persist, AUTOSAVE_MAX_WAIT);
  };

  // Send unsaved edits when leaving the page or this view.
  useEffect(() => {
    registerFlush({
      flush: async () => {
        await persist();
        return sameDraft(draftRef.current, savedRef.current);
      },
      discard: () => {
        discarded.current = true;
        clearTimers();
      },
    });
    registerEditor({ rebase });
    const leave = () => void persist(true);
    // Closing or reloading with edits not yet saved asks first; the save
    // starts now, so staying usually finds it done.
    const warn = (event: BeforeUnloadEvent) => {
      if (
        deleted.current ||
        discarded.current ||
        sameDraft(draftRef.current, savedRef.current)
      )
        return;
      void persist(true);
      event.preventDefault();
      event.returnValue = "";
    };
    window.addEventListener("pagehide", leave);
    window.addEventListener("beforeunload", warn);
    return () => {
      window.removeEventListener("pagehide", leave);
      window.removeEventListener("beforeunload", warn);
      registerFlush(null);
      registerEditor(null);
      leave();
    };
  }, []);

  const save = async () => {
    setNotice("");
    setBusy(true);
    await persist(false, false);
    if (!failed.current) {
      versionClosed.current = true;
      setCheckpointed(true);
      setNotice("Version saved; your next edits start a new one");
    }
    setBusy(false);
  };

  const copy = (title: string) =>
    onCopy({ title, content: draftRef.current.content });

  const changeTitle = (title: string) => {
    if (!renameConfirmed && hasHistory && title !== savedRef.current.title) {
      setPendingTitle(title);
      return;
    }
    update({ ...draftRef.current, title });
  };

  const confirmRename = () => {
    setRenameConfirmed(true);
    if (pendingTitle !== null)
      update({ ...draftRef.current, title: pendingTitle });
    setPendingTitle(null);
    titleInput.current?.focus();
  };

  const copyTitle = `Copy of ${draftRef.current.title}`;
  const saveTip = busy
    ? "Saving this version…"
    : status === "conflict"
      ? `Reload the ${type} before saving a version`
      : checkpointed
        ? "Saved as a version; your next edits start a new one"
        : `Keep this ${type} as it is now in History; your next edits start a new version`;

  const confirmDelete = async () => {
    setDeleting(true);
    setError("");
    clearTimers();
    deleted.current = true;
    try {
      await onDelete();
    } catch (failure) {
      deleted.current = false;
      setError(message(failure, `Could not delete the ${type}`));
      setDeleting(false);
      setConfirmingDelete(false);
    }
  };

  return (
    <form
      id="document-form"
      className="document-form"
      onSubmit={(event) => {
        event.preventDefault();
        if (!busy) void save();
      }}
    >
      <div className="document-title-row">
        <input
          ref={titleInput}
          id="document-title"
          className="document-title"
          type="text"
          aria-label={`${TYPE_LABELS[type]} title`}
          value={draft.title}
          maxLength={200}
          disabled={status === "conflict"}
          readOnly={pendingTitle !== null}
          placeholder={today()}
          onChange={(event) => changeTitle(event.target.value)}
        />
        <TypeChip type={type} />
      </div>
      {pendingTitle !== null && (
        <div
          id="document-rename-warning"
          className="document-rename-warning"
          role="alertdialog"
          aria-labelledby="document-rename-warning-text"
        >
          <p id="document-rename-warning-text">
            Rename this {type}? Its history keeps the current name: earlier
            versions still show “{savedRef.current.title}”, and restoring one
            brings that name back. To keep this {type} as it is, make a copy and
            rename the copy instead.
          </p>
          <div className="actions">
            <button
              id="document-rename-copy"
              type="button"
              onClick={() => {
                setPendingTitle(null);
                void copy(copyTitle);
              }}
            >
              Make a copy instead
            </button>
            <button
              id="document-rename-confirm"
              type="button"
              className="secondary"
              onClick={confirmRename}
            >
              Rename
            </button>
            <button
              id="document-rename-cancel"
              type="button"
              className="quiet"
              onClick={() => {
                setPendingTitle(null);
                titleInput.current?.focus();
              }}
            >
              Cancel
            </button>
          </div>
        </div>
      )}
      <RichText
        id="document-editor"
        initial={initial.content}
        uploadImage={(file) => uploadDocumentImage(documentId, file)}
        deleteImage={deleteDocumentImage}
        onImageError={setError}
        onImageNotice={setImageNotice}
        readOnly={status === "conflict"}
        label={TYPE_LABELS[type]}
        placeholder={`Write the ${type}…`}
        onChange={(content) => update({ ...draftRef.current, content })}
        onEditor={(editor) => (quill.current = editor)}
        onReady={(content) => {
          // Quill normalizes what it loads, so that is the saved baseline.
          draftRef.current = { ...draftRef.current, content };
          savedRef.current = { ...savedRef.current, content };
          setDraft(draftRef.current);
        }}
      />
      <div className="actions document-save-bar">
        <IconButton
          id="document-delete"
          icon="hero-trash"
          danger
          label={`Delete this ${type}`}
          disabled={deleting || confirmingDelete}
          onClick={() => setConfirmingDelete(true)}
        />
        <button
          id="document-copy"
          type="button"
          className="secondary"
          disabled={status === "conflict"}
          title={`Start a new ${type} with this content and its own history`}
          onClick={() => void copy(copyTitle)}
        >
          Create a Copy
        </button>
        <span id="document-save-status" className="muted" role="status">
          {status === "saving"
            ? "Saving…"
            : status === "pending"
              ? "Unsaved changes"
              : status === "saved"
                ? `All changes saved ${timestamp(target.current.updatedAt)}`
                : "Changes save automatically"}
        </span>
        {/* The tip sits on a wrapper: disabled buttons get no hover. */}
        <span className="document-save-tip" data-tooltip={saveTip}>
          <button
            id="document-save"
            type="submit"
            aria-busy={busy}
            aria-description={saveTip}
            disabled={busy || status === "conflict" || checkpointed}
          >
            Save version
          </button>
        </span>
      </div>
      {error && (
        <p role="alert">
          {error}
          {status === "conflict" && (
            <>
              {" "}
              Your latest edits weren't saved; copy anything you need, then{" "}
              <button type="button" className="quiet small" onClick={onReload}>
                reload the {type}
              </button>
              .
            </>
          )}
        </p>
      )}
      {notice && <p role="status">{notice}</p>}
      {imageNotice && (
        <p id="document-image-notice" role="status">
          {imageNotice}
        </p>
      )}
      {confirmingDelete && (
        <DeleteDocumentDialog
          title={savedRef.current.title}
          type={type}
          deleting={deleting}
          onConfirm={() => void confirmDelete()}
          onClose={() => setConfirmingDelete(false)}
        />
      )}
    </form>
  );
}

// Asked when the edits couldn't be saved before opening another document.
function UnsavedEditsDialog({
  title,
  type,
  onDiscard,
  onClose,
}: {
  title: string;
  type: DocumentType;
  onDiscard: () => void;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => dialog?.close();
  }, []);
  return (
    <dialog
      ref={ref}
      id="document-unsaved-dialog"
      aria-labelledby="document-unsaved-title"
      aria-describedby="document-unsaved-description"
      onCancel={(event) => {
        event.preventDefault();
        onClose();
      }}
    >
      <h2 id="document-unsaved-title">Discard unsaved edits?</h2>
      <p id="document-unsaved-description">
        Your latest edits to “{title}” couldn’t be saved. Stay to copy them or
        try again; opening another document now loses them.
      </p>
      <div className="dialog-footer">
        <button
          id="document-unsaved-cancel"
          type="button"
          className="secondary"
          onClick={onClose}
        >
          Stay on this {type}
        </button>
        <button
          id="document-unsaved-discard"
          type="button"
          className="danger"
          onClick={onDiscard}
        >
          Discard and open
        </button>
      </div>
    </dialog>
  );
}

function DeleteDocumentDialog({
  title,
  type,
  deleting,
  onConfirm,
  onClose,
}: {
  title: string;
  type: DocumentType;
  deleting: boolean;
  onConfirm: () => void;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => dialog?.close();
  }, []);
  return (
    <dialog
      ref={ref}
      id="document-delete-dialog"
      aria-labelledby="document-delete-title"
      aria-describedby="document-delete-description"
      onCancel={(event) => {
        event.preventDefault();
        if (!deleting) onClose();
      }}
    >
      <h2 id="document-delete-title">Delete this {type}?</h2>
      <p id="document-delete-description">
        “{title}” and its whole history will be deleted. This can’t be undone.
      </p>
      <div className="dialog-footer">
        <button
          id="document-delete-cancel"
          type="button"
          className="secondary"
          disabled={deleting}
          onClick={onClose}
        >
          Cancel
        </button>
        <button
          id="document-delete-confirm"
          type="button"
          className="danger"
          aria-busy={deleting}
          disabled={deleting}
          onClick={onConfirm}
        >
          {deleting ? "Deleting…" : `Delete ${type}`}
        </button>
      </div>
    </dialog>
  );
}

function RichText({
  id,
  initial,
  readOnly,
  label,
  placeholder,
  onChange,
  onReady,
  onEditor,
  uploadImage,
  deleteImage,
  onImageError,
  onImageNotice,
}: {
  id: string;
  initial: Record<string, any>;
  readOnly: boolean;
  label: string;
  placeholder?: string;
  onChange?: (content: Record<string, any>) => void;
  onReady?: (content: Record<string, any>) => void;
  onEditor?: (editor: Quill | null) => void;
  uploadImage?: (file: File) => Promise<string>;
  deleteImage?: (url: string) => Promise<void>;
  onImageError?: (message: string) => void;
  onImageNotice?: (message: string) => void;
}) {
  const host = useRef<HTMLDivElement>(null);
  const editor = useRef<Quill | null>(null);
  const editable = !!onChange;
  const changeHandler = useRef(onChange);
  changeHandler.current = onChange;
  const imageHandlers = useRef({ uploadImage, onImageError, onImageNotice });
  imageHandlers.current = { uploadImage, onImageError, onImageNotice };
  // The image clicked in the editor, and the one waiting for confirmation.
  const [chosenImage, setChosenImage] = useState<ChosenImage | null>(null);
  const [deletingImage, setDeletingImage] = useState<string | null>(null);
  const [imageBusy, setImageBusy] = useState(false);
  const [ticketIds, setTicketIds] = useState<string[]>([]);
  const titles = useQuery({
    queryKey: ["ticket-titles", ticketIds],
    queryFn: async () =>
      (
        (await unwrap(
          rpc.linearTicketTitles({
            headers: headers(),
            input: { identifiers: ticketIds },
          }),
        )) as { titles: Record<string, string> }
      ).titles,
    enabled: ticketIds.length > 0,
    staleTime: 5 * 60_000,
    placeholderData: keepPreviousData,
  });
  const titlesRef = useRef<Record<string, string>>({});
  titlesRef.current = titles.data ?? {};
  const [pullRequestUrls, setPullRequestUrls] = useState<string[]>([]);
  const pullRequestTitles = useQuery({
    queryKey: ["pull-request-titles", pullRequestUrls],
    queryFn: async () =>
      (
        (await unwrap(
          rpc.pullRequestTitles({
            headers: headers(),
            input: { urls: pullRequestUrls },
          }),
        )) as { titles: Record<string, string> }
      ).titles,
    enabled: pullRequestUrls.length > 0,
    staleTime: 5 * 60_000,
    placeholderData: keepPreviousData,
  });
  const pullRequestTitlesRef = useRef<Record<string, string>>({});
  pullRequestTitlesRef.current = pullRequestTitles.data ?? {};
  // Drawn outside the editor, whose scrolling would clip it.
  const [tooltip, setTooltip] = useState<LinkTooltip | null>(null);

  useEffect(() => {
    if (editor.current && titles.data)
      showTicketTitles(editor.current.root, titles.data);
  }, [titles.data]);

  useEffect(() => {
    if (editor.current && pullRequestTitles.data)
      showPullRequestTitles(editor.current.root, pullRequestTitles.data);
  }, [pullRequestTitles.data]);

  useEffect(() => {
    const element = host.current;
    if (!element) return;
    const container = document.createElement("div");
    element.append(container);
    // Chosen, pasted and dropped images are uploaded, then linked in place.
    const insertImages = async (
      range: { index: number; length: number },
      files: File[],
    ) => {
      const { uploadImage, onImageError } = imageHandlers.current;
      const quill = editor.current;
      if (!uploadImage || !quill?.isEnabled()) return;
      let index = range.index;
      let replace = range.length;
      for (const file of files) {
        try {
          const url = await uploadImage(file);
          quill.updateContents(
            new Delta().retain(index).delete(replace).insert({ image: url }),
            "user",
          );
          replace = 0;
          index += 1;
          quill.setSelection(index, "silent");
        } catch (failure) {
          onImageError?.(
            failure instanceof Error
              ? failure.message
              : "Could not upload the image",
          );
        }
      }
    };
    const quill = new Quill(container, {
      theme: "snow",
      modules: {
        toolbar: editable ? TOOLBAR : false,
        uploader: { mimetypes: IMAGE_TYPES, handler: insertImages },
        keyboard: {
          bindings: {
            // The third dash of a plain line that is only dashes draws a
            // horizontal line.
            divider: {
              key: "-",
              collapsed: true,
              prefix: /^--$/,
              suffix: /^$/,
              handler(
                this: { quill: Quill },
                range: { index: number },
                context: { format: Record<string, unknown> },
              ) {
                // Lists, headings, quotes and code keep their dashes.
                if (BLOCK_FORMATS.some((name) => context.format[name]))
                  return true;
                const start = range.index - 2;
                this.quill.deleteText(start, 2, "user");
                this.quill.insertEmbed(start, "divider", true, "user");
                this.quill.setSelection(start + 1, "silent");
                return false;
              },
            },
          },
        },
      },
      formats: FORMATS,
      readOnly: !editable,
      placeholder: editable ? placeholder : undefined,
    });
    editor.current = quill;
    onEditor?.(quill);
    quill.root.id = id;
    quill.root.setAttribute("role", "textbox");
    quill.root.setAttribute("aria-multiline", "true");
    quill.root.setAttribute("aria-label", label);
    if (!editable) quill.root.setAttribute("aria-readonly", "true");
    quill.clipboard.addMatcher(Node.TEXT_NODE, linkPastedUrls);
    // One notice per paste, however many images it left out.
    let leftOut = 0;
    quill.clipboard.addMatcher("IMG", (_node, delta) =>
      keepOwnImages(delta, () => {
        if (leftOut++ === 0)
          window.setTimeout(() => {
            imageHandlers.current.onImageNotice?.(leftOutNotice(leftOut));
            leftOut = 0;
          });
      }),
    );
    quill.setContents(initial as Parameters<Quill["setContents"]>[0], "silent");
    linkTickets(quill);
    // Asks for the titles of any new ticket IDs and PRs and labels the links.
    const syncTickets = () => {
      const ids = [...new Set(ticketAnchors(quill.root).map(([, id]) => id))]
        .sort()
        .slice(0, 100);
      setTicketIds((current) =>
        current.join() === ids.join() ? current : ids,
      );
      showTicketTitles(quill.root, titlesRef.current);
      const urls = [
        ...new Set(pullRequestAnchors(quill.root).map(([, url]) => url)),
      ]
        .sort()
        .slice(0, 100);
      setPullRequestUrls((current) =>
        current.join() === urls.join() ? current : urls,
      );
      showPullRequestTitles(quill.root, pullRequestTitlesRef.current);
    };
    syncTickets();
    const snapshot = () => JSON.parse(JSON.stringify(quill.getContents()));
    onReady?.(snapshot());
    // Quill updates its selection after text-change, so link once it settles.
    let linkTimer: number | undefined;
    const relink = () => {
      window.clearTimeout(linkTimer);
      linkTimer = window.setTimeout(() => {
        const caret = quill.getSelection()?.index ?? null;
        const linkedUrls = linkUrls(quill, caret);
        if (linkTickets(quill, caret) || linkedUrls)
          changeHandler.current?.(snapshot());
        syncTickets();
      });
    };
    const changed = (_delta: unknown, _old: unknown, source: string) => {
      changeHandler.current?.(snapshot());
      if (source === "user") relink();
    };
    quill.on("text-change", changed);
    // Links the ID just typed once the cursor moves away from it.
    if (editable) quill.on("selection-change", relink);
    const tooltipAnchor = (target: EventTarget | null) =>
      target instanceof Element
        ? target.closest<HTMLAnchorElement>("a[data-tooltip]")
        : null;
    const showTooltip = (event: MouseEvent) => {
      const anchor = tooltipAnchor(event.target);
      if (!anchor) return;
      const { left, top } = anchor.getBoundingClientRect();
      setTooltip({ text: anchor.dataset.tooltip!, left, top });
    };
    const hideTooltip = (event: MouseEvent) => {
      const anchor = tooltipAnchor(event.target);
      if (anchor && !anchor.contains(event.relatedTarget as Node | null))
        setTooltip(null);
    };
    const clearTooltip = () => {
      setTooltip(null);
      setChosenImage(null);
    };
    // Clicking an image offers to delete it for good.
    const chooseImage = (event: MouseEvent) => {
      const image = event.target;
      if (
        !(image instanceof HTMLImageElement) ||
        !quill.isEnabled() ||
        !image.getAttribute("src")?.startsWith(IMAGE_PATH)
      )
        return;
      const { left, bottom } = image.getBoundingClientRect();
      setChosenImage({ src: image.getAttribute("src")!, left, top: bottom });
    };
    // A deleted image shows its alt text in place of a broken picture.
    const markMissing = (event: Event) => {
      if (!(event.target instanceof HTMLImageElement)) return;
      event.target.alt = "Image deleted";
      event.target.classList.add("document-image-missing");
    };
    // Sizes the editor so the document page fills the window below the top
    // bar. Scrolled down, the page's top sits a gap under the top bar. Above
    // that, while the Documents panel still shows, the editor and History are
    // shorter by its height, so the Save bar still sits at the window's bottom.
    // The page keeps the scrolled-down height, so the scroll range stays put.
    // The CSS keeps at least five lines.
    const fit = () => {
      const panel = element.closest<HTMLElement>(".document-main");
      const editorBox = quill.root.getBoundingClientRect();
      // In full page the panel is a fixed box: fill it, down to whatever
      // follows the editor (the Save bar, notices).
      if (panel?.closest(".document-page-full")) {
        const style = getComputedStyle(panel);
        const contentBottom = Math.max(
          ...[...panel.children].map(
            (child) => child.getBoundingClientRect().bottom,
          ),
        );
        const height = `${Math.floor(
          panel.getBoundingClientRect().bottom -
            parseFloat(style.borderBottomWidth) -
            parseFloat(style.paddingBottom) -
            (contentBottom - editorBox.bottom) -
            editorBox.top,
        )}px`;
        if (element.style.getPropertyValue("--document-editor-fit") !== height)
          element.style.setProperty("--document-editor-fit", height);
        return;
      }
      const page = element.closest<HTMLElement>(".document-page");
      if (!panel || !page) return;
      const pageBox = page.getBoundingClientRect();
      // Under the page: the bottom padding, borders and margins of it and its
      // ancestors.
      let belowPage = 0;
      for (let node: Element | null = page; node; node = node.parentElement) {
        const style = getComputedStyle(node);
        belowPage +=
          parseFloat(style.marginBottom) +
          (node === page
            ? 0
            : parseFloat(style.paddingBottom) +
              parseFloat(style.borderBottomWidth));
      }
      const topbar = document.querySelector(".topbar");
      const pinnedTop =
        (topbar ? topbar.getBoundingClientRect().bottom : 0) + PAGE_GAP;
      const pageHeight = Math.floor(window.innerHeight - pinnedTop - belowPage);
      // How far the page still is from where it pins.
      const shrink = Math.max(0, Math.round(pageBox.top - pinnedTop));
      // The panel above and below the editor.
      const around =
        editorBox.top -
        pageBox.top +
        (panel.getBoundingClientRect().bottom - editorBox.bottom);
      const set = (target: HTMLElement, name: string, value: number) => {
        if (target.style.getPropertyValue(name) !== `${value}px`)
          target.style.setProperty(name, `${value}px`);
      };
      set(page, "--document-page-height", pageHeight);
      set(page, "--document-panel-height", pageHeight - shrink);
      set(
        element,
        "--document-editor-fit",
        Math.floor(pageHeight - shrink - around),
      );
    };
    const layout = new ResizeObserver(fit);
    // Keeps the line being typed in view: inside the editor, which a notice or
    // error under it can shrink, and above the Save bar, which sticks over the
    // editor's bottom until the page is scrolled down.
    const revealCaret = () => {
      const range = quill.getSelection();
      if (!range || !quill.hasFocus()) return;
      quill.scrollSelectionIntoView();
      const bar = element
        .closest(".document-main")
        ?.querySelector(".document-save-bar");
      const bounds = quill.getBounds(range.index, range.length);
      if (!bar || !bounds) return;
      const box = quill.container.getBoundingClientRect();
      // The line and the room under it, which near the end is the editor's
      // bottom edge.
      const bottom = Math.min(
        box.bottom,
        box.top + bounds.bottom + SCROLL_ROOM,
      );
      const hidden = bottom - bar.getBoundingClientRect().top + 8;
      if (hidden > 0) window.scrollBy(0, hidden);
    };
    const keepCaret = new ResizeObserver(revealCaret);
    keepCaret.observe(quill.root);
    const typed = (_delta: unknown, _old: unknown, source: string) => {
      if (source === "user") requestAnimationFrame(revealCaret);
    };
    quill.on("text-change", typed);
    const page = element.closest(".documents");
    if (page) layout.observe(page);
    // Entering or leaving full page resizes the panel.
    const panel = element.closest(".document-main");
    if (panel) layout.observe(panel);
    window.addEventListener("resize", fit);
    window.addEventListener("scroll", fit, { passive: true });
    fit();
    quill.root.addEventListener("mouseover", showTooltip);
    quill.root.addEventListener("mouseout", hideTooltip);
    if (editable) quill.root.addEventListener("click", chooseImage);
    quill.root.addEventListener("error", markMissing, true);
    quill.on("text-change", clearTooltip);
    window.addEventListener("scroll", clearTooltip, true);
    return () => {
      window.clearTimeout(linkTimer);
      layout.disconnect();
      keepCaret.disconnect();
      quill.off("text-change", typed);
      window.removeEventListener("resize", fit);
      window.removeEventListener("scroll", fit);
      quill.root.removeEventListener("mouseover", showTooltip);
      quill.root.removeEventListener("mouseout", hideTooltip);
      quill.root.removeEventListener("click", chooseImage);
      quill.root.removeEventListener("error", markMissing, true);
      quill.off("text-change", clearTooltip);
      window.removeEventListener("scroll", clearTooltip, true);
      setTooltip(null);
      quill.off("text-change", changed);
      quill.off("selection-change", relink);
      editor.current = null;
      onEditor?.(null);
      // Snow puts the toolbar beside the container, so clear both.
      element.replaceChildren();
    };
    // Recreated per revision via `key`; `initial` is only the starting value.
  }, [editable]);

  useEffect(() => {
    if (editable) editor.current?.enable(!readOnly);
  }, [editable, readOnly]);

  // A click anywhere but the image or its button puts the button away.
  useEffect(() => {
    if (!chosenImage) return;
    const away = (event: PointerEvent) => {
      const target = event.target as Element | null;
      if (!target?.closest?.("#document-image-actions, .ql-editor img"))
        setChosenImage(null);
    };
    document.addEventListener("pointerdown", away, true);
    return () => document.removeEventListener("pointerdown", away, true);
  }, [chosenImage]);

  const confirmDeleteImage = async () => {
    const quill = editor.current;
    if (!deletingImage || !deleteImage || !quill) return;
    setImageBusy(true);
    try {
      await deleteImage(deletingImage);
      // Last first, so earlier positions stay put.
      const positions: number[] = [];
      let index = 0;
      for (const op of quill.getContents().ops) {
        const length = typeof op.insert === "string" ? op.insert.length : 1;
        if ((op.insert as { image?: unknown })?.image === deletingImage)
          positions.push(index);
        index += length;
      }
      for (const position of positions.reverse())
        quill.deleteText(position, 1, "user");
      setDeletingImage(null);
    } catch (failure) {
      setDeletingImage(null);
      imageHandlers.current.onImageError?.(
        failure instanceof Error
          ? failure.message
          : "Could not delete the image",
      );
    } finally {
      setImageBusy(false);
    }
  };

  return (
    <>
      <div
        ref={host}
        className={`document-editor-host${editable ? "" : " document-editor-readonly"}`}
      />
      {tooltip &&
        createPortal(
          <div
            className="document-link-tooltip"
            role="tooltip"
            style={{ left: tooltip.left, top: tooltip.top }}
          >
            {tooltip.text}
          </div>,
          document.body,
        )}
      {chosenImage &&
        deleteImage &&
        createPortal(
          <div
            id="document-image-actions"
            className="document-image-actions"
            style={{ left: chosenImage.left, top: chosenImage.top }}
          >
            <button
              id="document-image-delete"
              type="button"
              className="danger small"
              onClick={() => {
                setDeletingImage(chosenImage.src);
                setChosenImage(null);
              }}
            >
              Delete image permanently
            </button>
          </div>,
          // Inside the app shell, where its button styles apply.
          host.current?.closest(".app-shell") ?? document.body,
        )}
      {deletingImage && (
        <DeleteImageDialog
          deleting={imageBusy}
          onConfirm={() => void confirmDeleteImage()}
          onClose={() => setDeletingImage(null)}
        />
      )}
    </>
  );
}

type ChosenImage = { src: string; left: number; top: number };

function DeleteImageDialog({
  deleting,
  onConfirm,
  onClose,
}: {
  deleting: boolean;
  onConfirm: () => void;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => dialog?.close();
  }, []);
  return (
    <dialog
      ref={ref}
      id="document-image-delete-dialog"
      aria-labelledby="document-image-delete-title"
      aria-describedby="document-image-delete-description"
      onCancel={(event) => {
        event.preventDefault();
        if (!deleting) onClose();
      }}
    >
      <h2 id="document-image-delete-title">Delete this image permanently?</h2>
      <p id="document-image-delete-description">
        It&rsquo;s removed from this document and from every earlier version,
        which show &ldquo;Image deleted&rdquo; in its place. This can&rsquo;t be
        undone.
      </p>
      <div className="dialog-footer">
        <button
          id="document-image-delete-cancel"
          type="button"
          className="secondary"
          disabled={deleting}
          onClick={onClose}
        >
          Cancel
        </button>
        <button
          id="document-image-delete-confirm"
          type="button"
          className="danger"
          aria-busy={deleting}
          disabled={deleting}
          onClick={onConfirm}
        >
          {deleting ? "Deleting…" : "Delete image"}
        </button>
      </div>
    </dialog>
  );
}
