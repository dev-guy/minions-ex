import React, { createContext, useContext, useEffect } from "react";
import Markdown, { type Components } from "react-markdown";
import remarkGfm from "remark-gfm";
import rehypeSlug from "rehype-slug";
import guide from "../../docs/user-guide.md";
import { navigate, useLocationPath } from "./routes";

// GitHub's "> [!WARNING]" alerts become a titled callout.
const alertTitles: Record<string, string> = {
  NOTE: "Note",
  TIP: "Tip",
  IMPORTANT: "Important",
  WARNING: "Warning",
  CAUTION: "Caution",
};
const source = guide.replace(
  /^> \[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\n/gm,
  (_, kind: string) => `> **${alertTitles[kind]}**\n>\n`,
);

// Whether this copy of the guide is the /guide page, whose sections have paths.
const SectionPaths = createContext(false);

const scrollToSection = (id: string, behavior: ScrollBehavior = "smooth") =>
  document.getElementById(id)?.scrollIntoView({ behavior, block: "start" });

// Links to a heading point at its /guide/<section> path. On the guide page a
// click follows it; elsewhere, as in Settings, it just scrolls to the heading.
function GuideLink({
  href = "",
  children,
}: React.AnchorHTMLAttributes<HTMLAnchorElement>) {
  const sectionPaths = useContext(SectionPaths);
  if (href.startsWith("#")) {
    const id = decodeURIComponent(href.slice(1));
    const path = `/guide/${encodeURIComponent(id)}`;
    return (
      <a
        href={path}
        onClick={(event) => {
          if (
            event.button !== 0 ||
            event.metaKey ||
            event.ctrlKey ||
            event.shiftKey ||
            event.altKey
          )
            return;
          event.preventDefault();
          if (sectionPaths) navigate(path);
          else scrollToSection(id);
        }}
      >
        {children}
      </a>
    );
  }
  // Links to other repository files only work on GitHub, not in the app.
  if (!/^(https?:|mailto:)/.test(href))
    return <span title={`See ${href} in the repository`}>{children}</span>;
  return (
    <a href={href} target="_blank" rel="noreferrer">
      {children}
    </a>
  );
}

const components: Components = {
  // The guide's title leads with the Minions logo.
  h1: ({ children, id }) => (
    <h1 id={id} className="user-guide-title">
      <img src="/images/minion-user.png" width="52" height="45" alt="" />
      {children}
    </h1>
  ),
  a: ({ href, children }) => <GuideLink href={href}>{children}</GuideLink>,
  // Guide images live in docs/images, served by the app at /guide-images.
  img: ({ src = "", alt }) => (
    <img
      src={
        typeof src === "string" && src.startsWith("images/")
          ? `/guide-images/${src.slice("images/".length)}`
          : src
      }
      alt={alt ?? ""}
      loading="lazy"
      onError={(event) => {
        event.currentTarget.hidden = true;
      }}
    />
  ),
  table: ({ children }) => (
    <div className="user-guide-table">
      <table>{children}</table>
    </div>
  ),
};

// With `sectionPaths`, the guide is the /guide page: /guide/<section> scrolls
// to that heading, on load and after a link, Back or Forward.
export default function UserGuide({
  sectionPaths = false,
}: {
  sectionPaths?: boolean;
}) {
  const here = useLocationPath();
  const section = sectionPaths
    ? here.path.match(/^\/guide\/([^/]+)/)?.[1]
    : undefined;
  useEffect(() => {
    if (!section) return;
    const frame = requestAnimationFrame(() =>
      scrollToSection(decodeURIComponent(section), "instant"),
    );
    return () => cancelAnimationFrame(frame);
  }, [here, section]);
  return (
    <SectionPaths.Provider value={sectionPaths}>
      <article id="user-guide" className="panel user-guide">
        <Markdown
          remarkPlugins={[remarkGfm]}
          rehypePlugins={[rehypeSlug]}
          components={components}
        >
          {source}
        </Markdown>
      </article>
    </SectionPaths.Provider>
  );
}
