import React from "react";
import Markdown, { type Components } from "react-markdown";
import remarkGfm from "remark-gfm";
import rehypeSlug from "rehype-slug";
import guide from "../../docs/user-guide.md";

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

// In-page links scroll to their heading instead of changing the URL hash,
// which the dashboard uses for its own navigation.
function GuideLink({
  href = "",
  children,
}: React.AnchorHTMLAttributes<HTMLAnchorElement>) {
  if (href.startsWith("#"))
    return (
      <a
        href={href}
        onClick={(event) => {
          event.preventDefault();
          document
            .getElementById(decodeURIComponent(href.slice(1)))
            ?.scrollIntoView({ behavior: "smooth", block: "start" });
        }}
      >
        {children}
      </a>
    );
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

export default function UserGuide() {
  return (
    <article id="user-guide" className="panel user-guide">
      <Markdown
        remarkPlugins={[remarkGfm]}
        rehypePlugins={[rehypeSlug]}
        components={components}
      >
        {source}
      </Markdown>
    </article>
  );
}
