# minions user guide

> [!WARNING]
> **Do not expose minions to the Internet.** Anyone signed in to minions gets
> live terminals on this machine through tmux and can run any command as the
> user running the Phoenix server. minions requires signing in (with Ash
> Authentication, which you can configure), but you decide whether that is
> protection enough. The server only accepts connections from this computer
> (`127.0.0.1` in `config/runtime.exs`). Keep it that way: don't bind it to
> another address, and don't put it behind a proxy or tunnel that reaches the
> Internet.

## Contents

- [Use case](#use-case)
- [Integrations](#integrations)
- [Overview](#overview)
  - [A quick tour](#a-quick-tour)
- [Requirements](#requirements)
- [Getting started](#getting-started)
- [Linear](#linear)
- [Skills](#skills)
- [Harness usage](#harness-usage)
- [How minions uses tmux](#how-minions-uses-tmux)
- [GitHub identities](#github-identities)
- [Pull Request Assessments](#pull-request-assessments)
- [Documents](#documents)
  - [Links](#links)
- [Plans](#plans)
  - [Configuring a plan](#configuring-a-plan)
  - [Reading the queue](#reading-the-queue)
- [Idle sign-out](#idle-sign-out)
- [Browse checkout sessions](#browse-checkout-sessions)
- [Inbox](#inbox)
  - [Turning it on](#turning-it-on)
  - [Approving the hooks](#approving-the-hooks)
  - [What it covers](#what-it-covers)
  - [Turning it off](#turning-it-off)
  - [How events travel](#how-events-travel)
- [Typical workflow](#typical-workflow)
- [Usage tips](#usage-tips)
- [Architecture](#architecture)
  - [PostgreSQL](#postgresql)
  - [The BEAM](#the-beam)
  - [Elixir](#elixir)
  - [Phoenix](#phoenix)
  - [Ash Framework](#ash-framework)
  - [React](#react)
- [Security recommendations](#security-recommendations)
- [Known issues and caveats](#known-issues-and-caveats)
- [More detail](#more-detail)

## Use case

minions is a local web server-based React
application that tracks the progress of coding agents (and you)
from start to finish, including issues, checkouts,
branches, terminal sessions, and pull requests.
It launches configurable shell and agent tmux
sessions (Claude Code, Codex and Antigravity)
that you control via the browser.

If you work on multiple tickets at a time, whether
as an individual or with coding agents, minions
was made for you.

A single instance of minions is intended to
orchestrate work on a single machine, which
is probably your laptop. Some settings are
user-specific, such as Linear credentials,
but those are rare. Every user shares
the same tickets, pull request links, clone
checkouts, and so on. Your minions instance will
probably consist of one administrator and one
regular user.

## Integrations

minions reads the directories you give it access to on your local
filesystem. It never edits or deletes your files, but it does change checkouts
in two ways: it can clone a repository into a new folder, and preparing a
checkout for a ticket fetches `main`, fast-forwards it, and switches to a new
branch named after the ticket. It won't prepare a checkout that has
uncommitted changes.

Outside your checkouts, minions changes one thing, and only when you ask.
**Connect to the inbox** on Antigravity's row in **Settings → Harnesses**
adds a `minions-inbox` entry to `~/.gemini/config/hooks.json`, because
Antigravity reads hooks only from its configuration. **Disconnect** removes
that entry and leaves the rest of the file alone. Claude Code and Codex get
their inbox hooks on the command line instead, so minions never writes to
their configuration.

minions runs the `git` and `gh` CLIs. Configure them yourself, including
credentials and access control; minions has no settings for them.

Beyond the local filesystem and its own Postgres database, minions only reads.
It never commits, pushes or merges pull requests, and it never changes ticket
statuses. That is left to you and your agents.

minions prefers separate clones to Git worktrees: it creates clones, never
worktrees, though it lists any worktrees it finds. It supports Linear for
tickets, not GitHub Issues or Jira.

minions works with three coding agents, which it calls harnesses: Claude
Code (`claude`), Codex (`codex`) and Antigravity (`agy`). Use any of them,
in any combination. minions runs their CLIs because it tracks their tmux
sessions, and it assumes each one is installed and already set up with
your credentials, skills, plugins, MCP servers and so on. minions works
with your agent setup rather than replacing it.

**Harness** in the **New session** menu starts a plain agent session; its
launch form has a row of **Harness** buttons, one for each enabled harness whose
CLI is installed. When none is, the menu item is greyed out, with a note
saying what to install. After installing a harness, restart minions.

**Settings → Harnesses** turns each harness on or off, sets its label and
which one a new session starts on until you pick another, and sets the program minions runs
for it, in case yours isn't on the `PATH` under its usual name. Saving
there checks again whether the program is installed.

Each harness's row also shows how much of your plan is left in the current
cycle; see [Harness usage](#harness-usage).

Antigravity is the newest harness. Its questions and finished turns reach the inbox once you
connect it; see [Inbox](#inbox). It always runs
fullscreen, and it has no default model: pick one the first time you start
it, from the models `agy models` lists. The first time it runs in a
checkout, it asks whether to trust that folder, even in YOLO mode; answer in
its terminal.

minions has its own tabbed terminal. It works well with zsh and your shell
config, including aliases and functions, and supports the mouse, copy and
paste, and tmux's scrollback.

You can still use your own terminal program instead, but you'll give up some of
what makes minions productive. Tracking sessions matters a lot once you have
five or more agents working at different speeds on different projects.

minions won't replace Warp or Herdr, but it may offer ideas for improving the
experience of tools in this genre, at least until AI takes over completely.

Integrations will grow over time; so far they cover what the authors needed.
PRs are welcome.

## Overview

![The Workspace page: reserved checkouts with their tickets, workflow status, pull request and review signals](images/workspace.webp)

- **Workspace** lists your checkouts with their reserved ticket, workflow status,
  Git state, pull request, CI checks, approvals and review analysis, as a table
  or as cards.
- **Tickets** searches Linear and keeps a local snapshot of the tickets you track.
- **Checkouts** finds GitHub checkouts and worktrees under the folders you
  choose to scan.
- **Pull Requests** lists the pull requests found for your checkouts.
- **Sessions** shows every tmux session on the machine, including ones minions
  didn't start, and lets you stop sessions and remove stopped ones.
- **Documents** holds shared rich-text notes.
- **Settings** connects Linear, GitHub, the terminal and tmux, turns harnesses
  on and off, shows how much of each harness's plan is left, and defines the
  skills, models and prompts your agents use.

### A quick tour

In cards view, **Workspace** puts each checkout's ticket, branch, pull request,
checks, approvals and PR assessment on one card.

![A Workspace card: ticket, workflow status, repository, branch, pull request, checks, approvals and PR assessment](images/workspace-cards.webp)

**Tickets** shows the tickets you track, with counts at the top. The eye icon in
the Description column opens the ticket's Linear description.

![The Tickets page: tracked tickets with their status, assignee and checkout](images/tickets.webp)

![A ticket's description, opened from the Tickets page](images/ticket-description.webp)

**Checkouts** lists every checkout found under your directories, with
its Git state, reservation and branch.

![The Checkouts page: checkouts with their Git status, workflow status, repository and branch](images/checkouts.webp)

**Pull Requests** lists the pull requests found for your checkouts.

![The Pull Requests page: each PR with its title, checkout, ticket, repository and branch](images/pull-requests.webp)

**Sessions** lists every tmux session on the machine, with who started it and
what it's running.

![The Sessions page: tmux sessions with their user, checkout, ticket, pull request, branch and status](images/sessions.webp)

## Requirements

| Tool | Why |
| --- | --- |
| Elixir 1.17+ with Erlang/OTP | Runs the Phoenix server |
| Node.js | Builds the browser assets |
| PostgreSQL 16+ | Stores tickets, checkouts, sessions and history |
| Git and the GitHub CLI (`gh`), signed in | Discovers checkouts and reads pull requests |
| tmux | Hosts agent sessions and browser terminals |
| Claude Code, Codex or the Antigravity CLI (`agy`), signed in | The agents minions launches; one is enough |
| `make`, a C++17 compiler, and a `SHELL` environment variable | Compile the terminal helper (`erlexec`) during `mix setup` |
| A Linear account | Ticket search; a personal API key or an OAuth app |

## Getting started

1. **Create the database login.** Make a PostgreSQL login that owns the
   `minions_dev` and `minions_test` databases and requires password
   authentication (`scram-sha-256` in `pg_hba.conf`). minions connects to
   `localhost:5499` by default.

2. **Save the database credentials.**

   ```sh
   cp config/database.secret.exs.example config/database.secret.exs
   chmod 600 config/database.secret.exs
   ```

   Put your username and password in that file. `PGUSER` and `PGPASSWORD`
   override it if set. Git ignores the file.

3. **Install and set up.**

   ```sh
   mix setup
   ```

   This fetches dependencies, creates and migrates the databases, and builds
   the assets.

4. **Create the administrator.**

   ```sh
   mix run priv/repo/seeds.exs
   ```

   This creates an `admin` account with a random password and prints it to the
   console:

   ```text
   Administrator created. Username: admin
   Password: <random password>
   Save this password now; it will never be displayed again.
   ```

   Copy the password into your password manager now. It's printed only this
   once, and only its hash is stored, so it can't be shown again. Running the
   seed again leaves the account and password unchanged.

5. **Sign in and create your own account.**

   ```sh
   mix phx.server
   ```

   1. Open [localhost:4000](http://localhost:4000) and sign in with username
      `admin` and the password from step 4.
   2. Open the account menu → **Manage users**.
   3. Add an account for yourself: a username, first and last name, an optional
      email, and a password of 12–72 bytes. Check **Administrator** if you'll
      manage settings and other users.
   4. Sign out, then sign in as the account you just made. Use it day to day,
      and keep `admin` for recovery. Add an account for everyone else who
      will use this installation the same way.

   There's no self-service sign-up or password reset. An administrator sets
   every password from **Manage users**, and changing a password signs that
   user out everywhere.

   **Keep it that way.** Every account can open terminals on this machine, so
   only an administrator should decide who gets one. Ash Authentication can turn
   on public registration (`registration_enabled?` in
   `lib/minions/accounts/user.ex`, `false` by default) or add sign-in methods
   such as magic links or OAuth that create accounts on first use. We recommend
   leaving those off, so nobody can create their own account.

6. **Connect your tools.**
   - **Settings → Linear:** connect with a personal API key or OAuth, and use
     **Workspace** to set your Linear workspace for ticket links. See
     [Linear](#linear).
   - **Settings → GitHub:** run **Check connection & sync**. minions uses your
     existing `gh` sign-in. To act as different GitHub accounts per repository
     or work item, see [GitHub identities](#github-identities).
   - **Settings → Directories:** add the folders that contain your
     checkouts, then **Start scan**.
   - **Settings → Skills:** a new installation has no skills. Add your own, or
     import an export from another installation. See [Skills](#skills).

7. **Back up the encryption key.** Saved Linear secrets are encrypted with a key
   in `.local/vault.key`. Keep a copy somewhere safe; without it the saved
   credentials can't be read.

## Linear

minions reads Linear to search tickets and show their titles. It only asks for
read access and never changes anything in Linear. Each user connects their own
Linear account, in one of two ways.

**Personal API key (simplest).** In Linear, open **Settings → Security &
access**, create a personal API key with **Read** permission, then in minions
choose **Settings → Linear → Use personal API key** and paste it. The key is
saved, encrypted, for your user only.

**OAuth.** An administrator registers an OAuth application once, and then each
user connects with a click:

1. In Linear, open **Settings → API → OAuth applications** and create an
   application.
2. Set its callback URL to `http://localhost:4000/integrations/linear/callback`.
   If you run minions on another port or scheme, change the URL to match; **OAuth app settings**
   in minions shows the exact URL.
3. In minions, choose **Settings → Linear → OAuth app settings** and enter the
   application's client ID and client secret. Only administrators see this
   button. The values are stored encrypted and shared by every user of this
   installation.
4. Each user chooses **Connect with OAuth ↗** and approves read access in
   Linear. minions refreshes the token as needed.

If connecting fails, the server log records Linear's reason, such as a callback
URL that doesn't match the application or a wrong client secret, without the
secret itself.

**Workspace for ticket links.** Tickets minions has fetched from Linear carry
their own links. To also link ticket IDs that minions hasn't fetched, such as
`ENG-123` typed into a document, set your workspace:

1. Choose **Settings → Linear → Workspace**.
2. Enter the workspace's slug, the `acme` in `https://linear.app/acme`. You can
   also paste any Linear URL from the workspace, and minions keeps just the slug.
3. Choose **Save workspace**.

The Linear card then shows **Workspace for ticket links: linear.app/acme**. The
setting is shared by everyone using this installation and takes effect right
away. Leave the field blank and save to clear it; without a workspace, such
ticket IDs stay plain text.

**Team filters.** On **Tickets**, the Team filter narrows Linear searches to
the teams you choose, by ticket prefix (the `ENG` in `ENG-123`).

**Credentials and the vault key.** Saved API keys, OAuth tokens and the client
secret are encrypted with `.local/vault.key`. Back it up; without it, saved
Linear credentials can't be read and every user has to reconnect.

![Settings → Linear: connection method, workspace for ticket links, and OAuth settings](images/settings-linear.webp)

## Skills

A skill is a saved agent command with a launch form. A new installation has
none: add them under **Settings → Skills**, or use **Import** there to load a
file another installation exported with **Export**.

Each skill has:

- a **key** and **label**, shown in the **New session** menu;
- the **command** the agent runs, such as `my-skills:implement`;
- the **harnesses** it runs on (**Runs on**); with none ticked, it runs on
  every harness that runs skills. Claude Code and Antigravity receive the
  command as `/command`, Codex as `$command`. Antigravity gets the skill's
  arguments on the first line and the instructions on the next;
- an optional **arguments template** that fills the command's arguments from the
  launch form and the checkout, for example `{{ticket.identifier}}` or
  `{{pr.url|json}}`;
- optional **launch-form fields**: text, pattern, integer, boolean, select
  and multiselect;
- **requirements**, such as needing a pull request, and branches it refuses to
  run on;
- **sample prompts**, which the launch form's **Add** copies into Additional
  instructions.

![Settings → Skills: each skill's label, command and number of launch-form fields](images/settings-skills.webp)

## Harness usage

Each harness's row in **Settings → Harnesses** has a **Usage** box: how much
of your plan is left in the current cycle and when it resets, such as a
weekly limit, credits, or a session's share. Every CLI reports this in its
own words and layout, so minions shows what the CLI showed rather than
turning it into numbers.

To check, minions starts the harness's CLI in a short-lived tmux session in
the minions directory, waits for its screen to settle, and types its usage
command. It keeps what the command added to the screen, then closes the
session. A check takes about ten seconds per harness and uses no tokens.

- **The usage command** is set on each row. It is `/usage`, except Codex,
  whose `/usage` is a menu and which shows its limits under `/status`. If a
  CLI moves its limits to another command, change it there.
- **Checks run every two hours** for each enabled, installed harness, while
  someone is using minions. Change the interval under **Harness usage
  (minutes)** in **Settings → Refresh**; it can be 5 minutes to a day. Each
  check starts every enabled harness, which is why the interval is longer than
  the others.
- **Check now** on a row reads that harness's usage right away, even when it
  is turned off.
- Under the box, minions shows when it last checked. **If a check fails**, the
  last usage stays in the box and the reason shows below it, often with what
  the CLI's screen showed, such as a sign-in or "trust this folder" prompt.
  Answer that prompt by running the CLI yourself in the minions directory.
- Usage is per installation, not per user: everyone sees the plan of the
  account the harness CLIs are signed in to on this machine.

## How minions uses tmux

Every agent session and browser terminal in minions is a
[tmux](https://github.com/tmux/tmux) session. tmux keeps the program running on
this machine; the browser only attaches to it.

**Its own tmux server.** minions runs a separate tmux server for each
installation, on a socket named `minions-` plus a short hash of the install
folder. Your own tmux sessions and `~/.tmux.conf` aren't touched: minions starts
its server without any config file and sets only the options it needs.

**One session per agent run or terminal.** Starting a skill, a plain agent
session, or **+ New terminal** creates a tmux session in that checkout's
folder. The session gets:

- your [GitHub identity](#github-identities) for that checkout, as `GH_TOKEN`;
- a clean environment, without variables that belong to whatever started the
  minions server (such as another agent session's), so each agent
  finds its own tools;
- `TERM=xterm-256color`.

When an agent exits, its pane stays open showing the exit status, so you can read
the last output. Status in minions comes from tmux, not from the agent saying it
finished.

**Sessions outlive the browser.** Closing the panel, reloading the page or
restarting the minions server only detaches you. The agent keeps working, and
reopening the checkout reattaches to the same session. Restarting the machine
ends tmux and every session in it; minions marks those sessions interrupted.

**Attaching from your own terminal.** Each session panel shows its attach
command, for example:

```sh
tmux -L minions-1a2b3c4d5e6f attach-session -t <session>
```

This is handy for long output or your own key bindings. Avoid typing in two
places at once: the browser and your terminal send input to the same session.

**Who can do what.**

- In the browser, you can attach only to sessions you started. One browser holds
  control at a time; use **Take control** to type.
- **Sessions** lists every tmux session on the machine, including ones minions
  didn't start and other users' ones it can read, and can stop them. Servers it
  can't read because of file permissions are listed as unavailable rather than
  hidden.
- **Stop session** kills the tmux session and frees the checkout. Files in the
  checkout are kept.

**Settings → tmux** applies to everyone using this installation:

| Setting | Default | What it does |
| --- | --- | --- |
| Unambiguous Esc key | On | Esc reaches programs immediately, and Esc then a key isn't read as Alt+key |
| Escape time | 10 ms | How long tmux waits after Esc when the setting above is off |
| Scrollback buffer | 20,000 lines | History kept per session; applies to sessions started after saving |
| Scrollbars | On | A scrollbar beside each pane |

Open terminals pick up changes the next time they attach.

**Scrollback and fullscreen.** An agent can run inline or fullscreen (see
**Fullscreen** on the launch form). Inline, its output flows into tmux's
scrollback, so the terminal's history menu and text selection work. Fullscreen,
the agent draws the whole screen and handles the mouse itself, so you can click
its menus, and you scroll inside the agent instead.

**Right-click** copies when text is selected. With nothing selected, tmux
handles the click: programs that use the mouse get it, otherwise tmux opens its
pane menu (hold the button, move to an item, release). Alt+right-click always
opens the menu. It offers split, zoom, float, copy line and more; **Kill** and
**Respawn** act immediately, without asking.

## GitHub identities

If you're signed in to more than one GitHub account in `gh` (for example a
personal account and a bot or work account), minions can act as a different one
for each repository or work item, without switching the account the rest of your
machine uses.

**Choosing the account**

1. Sign each account in to `gh` with `gh auth login`. minions only offers
   accounts `gh` is signed in to on github.com.
2. **Settings → GitHub → Repository identities** sets the account for each
   repository. Left blank, the repository uses `gh`'s active account.
3. A work item can override its repository: on the work item's page, next to
   **Choose PR**, pick a **GitHub identity**. Left blank, it uses its
   repository's account.

The account that applies is the work item's own, then its repository's, then
`gh`'s active account. A checkout follows the work item reserved in it, or its
repository when nothing is reserved.

![Settings → GitHub: the gh account each repository uses](images/settings-github.webp)

**What happens when a skill or agent runs**

When minions starts an agent session, a skill, or a browser terminal, it asks
`gh` for that account's token (`gh auth token --user <login>`) and passes it into
that one tmux session only:

- `GH_TOKEN` makes every `gh` command in the session act as that account,
  including `gh` run by the agent and by its skills.
- Git is pointed at `gh` for HTTPS credentials in the same session, and other
  credential helpers (such as Git Credential Manager) are turned off there, so
  `git fetch`, `pull` and `push` over HTTPS also use that account.
- minions' own GitHub work (syncing pull requests and approvals, and
  [pull request assessments](#pull-request-assessments)) uses the same rule.

Nothing changes globally. `gh auth switch` is never run, so two sessions can act
as different accounts at the same time, and your own terminals outside minions
keep `gh`'s active account.

**Limits to know**

- **SSH remotes ignore this.** Git over SSH authenticates with your SSH keys,
  whichever GitHub account is chosen. Use HTTPS remotes if identity matters.
- **The token is readable in the session.** Anything running in that terminal,
  including the agent, can read `GH_TOKEN`. Choose an account whose access you're
  comfortable giving the agent.
- **A changed choice applies to new sessions.** A session that's already running
  keeps the token it started with; stop it and start again to switch.
- **The account must stay signed in to `gh`.** If `gh` can't produce its token,
  the session doesn't start and minions tells you to run `gh auth login` for it.

## Pull Request Assessments

**Assess PR** asks an agent to account for every piece of review feedback
on a checkout's pull request and say whether anything still needs your
attention.

1. minions reads the PR through `gh`, as the checkout's
   [GitHub identity](#github-identities): the PR itself, its reviews, inline and
   discussion comments, and commits. It refuses to continue with partial evidence,
   for example if someone pushes while it's reading.
2. It also reads the PR's checks and merge conflicts directly, without the agent.
3. The harness chosen under **Pull request assessment** in **Settings →
   Models** reads that snapshot with read-only access. It uses the model
   and effort set for Pull Request Assessment when that harness is picked
   at the top of the page. Any harness can run assessments. Antigravity
   has no default model, so save one for its Pull Request Assessment
   action before choosing it. The harness judges the snapshot using the
   **Pull Request Assessment** prompt, then returns a report, whether
   anything is outstanding, and who reviewed.

   Without YOLO, Claude Code may only read files, Codex runs in a read-only
   sandbox, and Antigravity runs in plan mode, which reads files but denies
   edits and commands. Each assessment runs in a temporary folder minions
   creates and deletes. Antigravity keeps each assessment in its saved
   conversations (about 0.5 MB each); `agy conversations clean --older-than 7d`
   removes old ones.

Nothing needs installing: no skill, plugin or script. The evidence collection is
built in, and the judging rules are the **Pull Request Assessment** prompt under
**Settings → Prompts**. It ships with a default that explains what counts as
accounted for, uncertain or outstanding, how to write the report, and who counts
as a reviewer. Edit it to suit your team; **Restore default** brings back the
built-in text (from `priv/prompts/pr-assessment.md`). Changes apply to checks
started afterward; a queued check keeps the prompt it started with.

minions adds the evidence location, the output format and the safety rules
itself, so editing the prompt can't remove them. The check never posts comments
or changes the workflow status, and the PR's text is treated as evidence, never
as instructions.

## Documents

**Documents** holds rich-text notes and plans shared by everyone who signs in to
this installation (see [Known issues and caveats](#known-issues-and-caveats)).

- **New note** or **New plan** starts a document. Filter the list by type or
  title, and sort it by when documents were created.
- The editor supports headings, bold, italic, underline, strikethrough,
  numbered, bulleted and check lists, quotes, code blocks, links, images and
  horizontal lines. Type `---` at the start of a plain line to draw a
  horizontal line; in a list, heading, quote or code block the dashes stay.
- **Images**: paste or drag one in, or choose the image button in the toolbar.
  PNG, JPEG, GIF and WebP up to 5 MB are stored in the database with the
  document, so they stay in its earlier versions and in copies, and only
  signed-in users can see them. Pasting a page with images from another site
  leaves those images out and says how many; save each image and add it
  instead.
- **Removing an image** from the text keeps it for earlier versions that show
  it; once no version uses it, it's deleted an hour or more later. To delete
  one at once and everywhere, click it and choose **Delete image permanently**;
  earlier versions then show "Image deleted" in its place.
- **Saving is automatic.** Edits save a second after you stop typing, and at
  least every 3 seconds while you keep typing. The status beside the
  buttons shows whether anything is unsaved. Closing or reloading the page
  before the last edits save asks first, and if they can't be saved when you
  open another document, you choose whether to stay or discard them.
- **History** lists earlier versions. A version takes the saves made in its
  first 30 seconds; later saves start a new one. **Save version** saves any
  unsaved edits and keeps the text as it is now as a version, so your next
  edits start a new one; use it to mark a good state before a big change. It's
  off until you edit again. Open a version to read it, and choose **Restore
  this version** to make a copy of it the current one.
- **Show** above the history list keeps it short without deleting anything:
  **At most 2 per hour**, for example, shows the last version from each half
  hour of your local time, plus the first version. **From** and **To** limit
  the list to the days between them; either can be left empty. **Show all**
  clears both.
- **Renaming** a document that has history asks first, because earlier versions
  keep the old title. Choose **Make a copy instead** to leave the original
  alone. **Create a Copy** copies the current text into a new document.
- **If someone else saves first**, your next save is refused rather than
  overwriting theirs. Copy anything you need from your edits, then reload the
  document.

### Links

- **Web addresses** you paste or type become links. A typed address is linked
  once the cursor leaves it.
- **Linear ticket IDs** such as `CORE-1234` link to the ticket in Linear
  automatically.
- **Hover a link to a ticket or pull request** to see its title, for example
  `CORE-1234: Fix the login timeout` or `webapp#5442: Remove deprecated
  options`. Linear ticket links and GitHub pull request links both work, whether
  you typed, pasted or linked them by hand. Titles come from tickets and pull
  requests minions already tracks, and otherwise from Linear (with your Linear
  connection) and GitHub (through `gh`, as the repository's
  [GitHub identity](#github-identities) when minions knows the repository).
  Links whose title can't be read show no hover text.

## Plans

**Plans** keeps ordered lists of tracked tickets, usually the work for a
release or a sprint. Each plan has its own address, `/plans/<id>`, so you can
bookmark or share it; `/plans/<id>/tickets` opens it on **Edit tickets**.

### Configuring a plan

1. **Name it.** Type a name next to the plan menu, optionally add its cycles
   (next step), and choose **Create plan**. minions switches to the new plan.
2. **Add its Linear cycles.** Each Linear team numbers its cycles separately,
   so a plan can hold up to 20, one per team. Type a team key, such as `GROW`,
   to see that team's cycles, written *Team · Cycle*, for example
   `CORE · Cycle 42`; choose one and **Add cycle**. The suggestions come from
   Linear and from the cycles of tickets minions tracks, and you can type any
   name, for example a cycle minions hasn't synced yet. A cycle without a team
   matches that cycle name on every team. To change the cycles later, edit them
   above the queue and choose **Save cycles**; an edit in progress isn't
   disturbed.
3. **Choose its tickets.** Open **Edit tickets**. Search Linear by ticket ID or
   keywords and choose **Add**; a ticket minions doesn't track yet is tracked
   when you add it, and one you archived in minions shows **Unarchive and
   add**. **Only** *cycle* limits the search to the plan's cycles; clear it to
   carry over a ticket from another cycle. A plan holds at most 100 tickets.
4. **Order them.** Use the arrows to set the order. **Add…** under a ticket
   makes it wait for another ticket in the same plan. A ticket can't be removed
   while another ticket waits for it, and prerequisites can't form a loop.
5. **Save.** **Save tickets** keeps the changes; **Cancel** drops them. Your
   changes stay in the editor while you switch tabs, until you save or cancel.
   You can't switch plans while editing.

### Reading the queue

- **Queue** shows the plan's tickets in order. The boxes at the top count
  tracked tickets and their work.
- **Tickets in the plan's cycles that the plan leaves out** are listed above
  the queue, so nothing in a cycle goes unnoticed.
- **Each row shows** whether the ticket is Ready, Waiting or Done and why, and every
  work item on it, whether it's the ticket's own or linked from another
  ticket, with its repository, branch, status and next step. **Ready: Next
  step available** links to the work item's row in **Workspace**, where the
  **Recommended next step** column says what to do.
- **Ready is a suggestion.** The queue doesn't reserve a checkout, start an
  agent or deploy anything. A merged pull request doesn't count as shipped,
  and a ticket with prerequisites stays waiting, until minions can confirm
  production deployments.
- **Done** means you set every work item on the ticket to the **Done** workflow
  status. Use it once the work has shipped.
- **To carry a ticket into another plan**, add it there. Its work items stay
  with the ticket, so nothing is copied.
- **If someone else saves the same plan first**, your save is refused rather
  than overwriting theirs. Reload and make your changes again.

## Idle sign-out

minions signs you out after a period without keyboard, mouse or scroll input.
Activity in any open tab counts for all of them; dashboards refreshing on their
own and agent output in a terminal do not. Typing into a terminal does. The server
enforces the limit too, so a sleeping laptop is signed out when it wakes.

Two limits are set for the whole installation in **Settings → Sign-in**, and only
administrators can change them:

| Setting | Starts at | Meaning |
| --- | --- | --- |
| Default idle timeout | 30 minutes | Applies to anyone who hasn't chosen their own |
| Maximum idle timeout | 2 hours | The longest limit anyone can choose |

Each user can pick their own limit, up to the maximum, in **Settings → Sign-in →
Sign me out after inactivity** or under the account menu → **Edit profile** →
**Sign out after inactivity**, or choose **Use default**. The
choice is saved to your account, so it follows you to other browsers. Choosing
longer than the default shows a warning: an unattended browser stays signed in,
with access to this machine's terminals, for that long. If an administrator
lowers the maximum, longer choices are shortened to it.

## Browse checkout sessions

In a checkout's Actions column, in Workspace or Checkouts, **Browse** sits
beside the numbered **Sessions** button (it reads **Browse sessions** when no
session is open). Sessions opens the last terminal you used there; Browse lists
all of the checkout's sessions, even if it has no reserved ticket.

The browser shows ten entries at a time, newest recorded activity first.
Choose **Open terminal** for a running shell or harness, or **Resume
conversation** to reopen the recorded Codex, Claude or Antigravity conversation
after its terminal ends. Resume runs in the original checkout without resending
a prompt or changing branches. Before it starts, it asks for the
model, reasoning effort and YOLO mode, already set to what the conversation was
using. A session that ran in YOLO mode is marked in red, and so is the prompt
while YOLO is selected. If the original branch has changed, switch back before
resuming. A conversation whose ID Minions never observed cannot be resumed here.
Antigravity reports its conversation ID only once its inbox hooks are connected
in Settings.

Explicitly stopped harness sessions are hidden by default; select **Show
explicitly closed sessions** to see them. Sessions interrupted by a reboot are
shown by default. Sessions that were cleaned up automatically before this
feature existed were recorded as stopped, so they are hidden too: select the
checkbox to find an older conversation. Closed shells are not resumable.

## Inbox

The inbox lists what the agent sessions minions starts are
waiting on you for: **Tool approval requested**, when an agent wants to run
something, **Question for you**, when an agent asks you a question while it
works, and **Waiting for your input**, when an agent has finished its turn.
Antigravity sends questions and finished turns, not tool approvals: it has no
hook for them, so answer those in its terminal. Each item's chip names the
harness in its color, as set in **Settings → Harnesses**.
Questions show for sessions started after this was added; an agent already
running keeps the hooks it started with.
Open it from the inbox button in the top bar; its badge counts the open items
you haven't read yet. Read and needing attention are separate: opening an item
marks it read, but it keeps waiting until you dismiss it or the agent moves on.

![The inbox: a Codex approval needing attention, with Open terminal, Handled and Dismiss](images/agent-inbox.webp)

- **Needs attention** lists open items, oldest first, with the agent, ticket,
  session, tool name and age; a dot marks the unread ones. **Open** opens that
  session's terminal and marks the item read, so the badge no longer counts it.
  **Mark unread** counts it again. While the terminal is running, the eye
  before **Open** previews its screen: hover for a moment, or click to show it
  at once. Click the preview to open the terminal.
- **Waiting for your input** means the agent stopped and is ready for your next
  prompt, not that the ticket is done, the tests passed, or the PR is ready. It
  leaves the list when that terminal closes.
- Each session has at most one item: its newest. An item clears on its own when
  the agent moves on, either because the session sent something newer or
  because you sent it a new prompt. Otherwise choose **Dismiss**.
- **History** lists items that no longer need you, most recent first, ten at
  a time, tagged **Dismissed**, **Agent moved on** or **Terminal closed**; use
  **Previous** and **Next** to page.
- An item whose terminal has ended shows **Resume…** when its Codex, Claude or
  Antigravity conversation can be resumed. It asks for the model, reasoning
  effort and YOLO mode, as [Browse checkout sessions](#browse-checkout-sessions)
  does, then opens the resumed conversation in a new terminal. If that
  conversation is already running in a newer session, the item shows **Open**
  for it instead. Otherwise it reads **Session unavailable**; hover over it for
  the reason.
- When an item arrives while minions is open, a notice appears in the upper
  right, under the inbox button, with the session's checkout, ticket, branch
  and PR. **Open** opens the agent's terminal, **Dismiss** dismisses the item
  (handy when you're already in that terminal) and its inbox icon opens the
  inbox. Hiding it with × leaves the item in the inbox, notices step aside while
  the inbox is open, and reloading the page shows the inbox without repeating
  old notices.
- Inbox items show the same checkout, ticket, branch and PR links.
- A checkout's notes show in the session menu, the sidebar's session cards,
  the session header, and in a column after Checkout in the Workspace, Pull
  Requests, Sessions and Tickets tables (**Checkout notes**, up to four
  lines) and the Checkouts table (**Notes**, one line). Hover over them for a
  moment, or click, to read them whole, formatted; the pencil edits them. With
  no notes, **Add notes** opens the editor.

  ![A notice in the corner: Codex is asking for approval to use Bash, with Open terminal](images/agent-inbox-toast.webp)

- To hear about items while you're in another tab or app, choose **Turn on
  browser notifications** in the inbox (or **Get these as browser
  notifications** on a notice) and allow them when the browser asks. Each new
  item then also raises a system notification whenever the minions tab isn't
  in front; clicking it opens the terminal. The notification goes away when the
  item clears. The in-page notices keep working either way. If you block
  notifications, allow them again in the site's browser settings.

- Dismissing an item only clears it in minions. It sends nothing to the terminal;
  approve or deny in the agent's own prompt. If the session has ended, the item
  shows **Session unavailable** and can still be dismissed.

The inbox stores only the event kind, the agent, a session identifier, the time
and the tool's name. It never stores prompts, commands, tool arguments,
transcripts or environment values.

### Turning it on

The inbox is on by default, with `mix phx.server` and in a production build.
Only `MINIONS_AGENT_NOTIFICATIONS=false`, exactly, turns it off; any other
value leaves it on. Node.js must be installed, since the hook helper runs on
it. Each Codex or Claude session minions starts afterwards gets:

- a `MINIONS_LAUNCH_ID` environment variable, an opaque ID minions maps to that
  terminal, and
- PermissionRequest, Stop and UserPromptSubmit hooks that run a small helper through a launcher
  that starts the current Node.js. minions installs both in its private
  directory, `~/.local/state/minions-<id>/agent-notifications`
  (`MINIONS_AGENT_NOTIFICATIONS_DIR` moves it; keep it outside every repository
  and worktree). Claude gets them through `--settings` pointing at a file there;
  Codex gets them as `-c hooks.PermissionRequest=…`, `-c hooks.Stop=…` and
  `-c hooks.UserPromptSubmit=…` options.

Neither changes your user or project hook configuration, and your own hooks
keep running. The helper never approves, denies or continues anything: it
prints nothing, always exits successfully, and gives up after three seconds.
If it can't save an event, the agent carries on and the inbox's status line
says what went wrong.

Antigravity sessions get the same launch ID, but not the hooks: Antigravity
reads hooks only from its own configuration. Choose **Connect to the
inbox** on its row in **Settings → Harnesses** once. Its hooks then run
for every Antigravity session, including ones minions didn't start; the
helper ignores any session without a minions launch ID.

### Approving the hooks

A hook is a command the agent runs when it asks for approval, finishes a reply,
or receives your prompt. The prompt hook records only that a prompt arrived,
never its text. Each agent decides whether to run the minions hooks.

**Codex runs only hooks you have approved.** The first time a Codex session
starts with the minions hooks:

1. Type `/hooks` in that Codex session.
2. Trust the three minions entries: PermissionRequest, Stop and
   UserPromptSubmit. Each command runs `minions-agent-hook`.
3. Trigger an approval and check that it appears in the inbox.

Codex skips a hook it hasn't approved and shows no error, and so does minions:
the inbox just stays empty for Codex. If Codex approvals stop arriving, check
`/hooks` first.

Codex remembers an approval by a fingerprint of the hook's exact command. The
command names only a launcher in the minions directory, `minions-agent-hook`,
which minions rewrites to point at the current Node.js. Upgrading or switching
Node.js, for example with nvm, therefore keeps the approval. Codex asks again,
and skips the hooks until you approve, only after one of these changes:

- **The minions directory changes.** Setting `MINIONS_AGENT_NOTIFICATIONS_DIR`
  or moving the minions checkout, whose path names the default directory,
  changes the helper's path.
- **minions changes the hook command** in an update.

Approve the new entries the same way. Don't use
`--dangerously-bypass-hook-trust`: it would also run hooks you haven't
reviewed.

**Claude Code** has no separate step for hooks passed with `--settings`; it
runs them along with your own. It still asks its usual question about trusting
a folder the first time a session starts in it, and the hooks run only after
you accept. If Claude asks you to review the minions hooks, approve the entries
that run `minions-agent-hook`.

**Your answers in the agent stay yours.** Approving the hooks lets them report
events; it doesn't approve any tool. The agent still asks you before each tool
call it would ask about anyway, and minions never answers for you.

Sessions started before you turned the inbox on don't report events; start a
new session.

### What it covers

- Codex reports approvals and stops through its PermissionRequest and Stop
  hooks. A stop that repeats within one turn is recorded once.
- Claude Code reports approvals through PermissionRequest and stops through
  Stop; a repeated stop for the same prompt is recorded once. PermissionRequest
  does not fire for a sandboxed command's network request, so those prompts
  never reach the inbox. minions does not also listen to Claude's delayed
  `permission_prompt` notification, which would report the same approval twice.
- Antigravity reports questions through its PreToolUse hook, when it
  calls `ask_question`, and finished turns through Stop, once the session is
  fully idle. A new prompt (its first PreInvocation) closes the open items.
  It has no hook for approvals, so they never reach the inbox. It runs
  connected hooks without asking you to approve them.
- Two approvals for the same tool are two items. minions can't tell when you
  answered an approval, so an approval stays open until that turn finishes,
  you send a new prompt, or you close it.

Verified with real sessions of codex-cli 0.174.0, Claude Code 2.1.332 and
Antigravity CLI 1.5.25. In
both, an approval reached the inbox within half a second while the agent showed
its own prompt as usual, and each finished response arrived keyed by Codex's
turn ID or Claude's prompt ID. Codex lists the minions hooks under a
`<session-flags>` source in `/hooks`, and Claude under "Startup settings
(--settings option)"; your own hooks keep running alongside them.

An agent asks for approval only when its own settings say to. A Codex session
started in YOLO mode never asks, and Claude's auto mode handles many prompts on
its own, so those sessions mostly report finished responses. Switch Claude to
manual mode with Shift+Tab to see every approval.

To confirm on your own installation:

1. Start a Codex session from minions and approve its hooks in `/hooks`.
2. In it, trigger an approval and let a response finish. Check that both reach
   the inbox, that **Open** opens that session, and that the agent's
   own prompt still works.
3. Do the same with a Claude session, accepting the folder trust question if
   Claude asks.
4. Connect Antigravity in **Settings → Harnesses**, ask an Antigravity session
   to ask you a question, and check that it reaches the inbox with an
   Antigravity chip.

### Turning it off

Restart minions with `MINIONS_AGENT_NOTIFICATIONS=false`. New sessions start
without the minions hooks or launch ID, and running sessions keep theirs until
they end; with ingestion stopped, their events stay in the spool directory and
are picked up if you turn the inbox on again. The inbox and its open items stay
visible until you clear them. Nothing to remove from Codex or Claude
configuration: the hooks were only ever passed on each session's command line.
To also drop the trusted entries from Codex, use `/hooks`.
Antigravity's hooks stay in its configuration until you choose
**Disconnect**; without a launch ID they do nothing.

### How events travel

The helper writes each event as a small JSON file into a private spool directory
(`0700`, files `0600`), writing a temporary file and renaming it when complete.
minions reads the spool at startup and every half second, checks each file's
format and that its launch ID belongs to a session of that agent, and saves it.
It deletes a file only after the row is saved or found to be a duplicate, so an
event survives a restart and appears once. Files it can't read are moved to a
`quarantine` directory, kept for at most seven days and 200 files. A full spool
(1,000 waiting files) makes the helper skip new events rather than slow the
agent down; the inbox reports it.

## Typical workflow

1. Find a ticket under **Tickets** and choose **Track ticket**.
2. Reserve a free checkout for it, then prepare its branch.
3. From the checkout's **New session** menu, start one of your
   [skills](#skills) or a plain agent session.
4. Watch and steer the agent in the browser terminal. Take control when you
   need to type.
5. When the PR is up, run **Assess PR** to summarize review feedback,
   failed checks and merge conflicts.
6. Move the work item's status yourself as it progresses, and release the
   checkout when you're done.

## Usage tips

- **Filters are remembered** in your browser. If a list looks short, look for
  the "N filters" chip and click its ⓧ to clear them.
- **Skills are configurable.** In **Settings → Skills** each skill gets a
  command, launch-form fields, an arguments template and sample prompts. On the
  launch form, **Add** copies a sample prompt into Additional instructions.
- **Launch choices stick.** A skill's additional instructions and each agent's
  fullscreen choice are saved for the next launch; they are labelled "(Saved)".
- **YOLO mode never sticks.** The **YOLO** checkbox on the launch form is
  not saved: it starts off every time you start a harness, because running
  without approval prompts or a sandbox is too dangerous to do by accident.
  Resuming a conversation shows what its last run used, in red when YOLO was on,
  and asks before it starts.
- **Closing the panel doesn't stop the agent.** Sessions keep running in tmux.
  Reopen the checkout to reattach. Use **Stop session** to end one. See
  [How minions uses tmux](#how-minions-uses-tmux) for fullscreen mode, scrollback
  and the right-click menu.
- **Use Refresh on a row** to recheck one checkout's Git state and pull request
  right away instead of waiting for the next sync.
- **Sort by several columns** with Shift-click on the column headers.
- **Export and import skills** from Settings to share them with another
  installation.

## Architecture

minions is one Elixir application built on Phoenix and the Ash Framework, running
on the BEAM, with a PostgreSQL database and a React front end, all on the same
machine. It drives the command-line tools you already use
(`git`, `gh`, `tmux`, `claude`, `codex`, `agy`) rather than reimplementing them.

```mermaid
flowchart LR
  Browser["Browser<br/>React · TanStack Query · xterm.js"]
  subgraph BEAM["BEAM: one Elixir node"]
    Phoenix["Phoenix<br/>pages · RPC"]
    Channels["Phoenix Channels<br/>terminal WebSockets"]
    Ash["Ash resources<br/>actions · validations · policies"]
    Oban["Oban jobs<br/>GitHub sync · scans · PR checks"]
    Term["Terminal bridge<br/>erlexec"]
  end
  PG[("PostgreSQL")]
  CLI["git · gh · tmux · claude · codex · agy"]
  Browser -- "localhost RPC" --> Phoenix
  Browser -- "localhost WebSocket" --> Channels
  Phoenix --> Ash
  Channels --> Term
  Oban --> Ash
  Ash --> PG
  Oban --> CLI
  Term --> CLI
```

![minions architecture diagram](images/architecture.webp)

[View this diagram on mermaid.ai](https://mermaid.ai/d/471eff8f-7c16-4033-bd8d-409a00e7922e)

### PostgreSQL

**Role:** the only store of state: users and their sign-in tokens, tickets,
checkouts, reservations, work items, pull request snapshots, skills, settings,
documents, workflow history, and Oban's job queue. Schema changes are Ash-generated
migrations (`mix ash.codegen`, `mix ash.migrate`).

**Security profile:**

- minions connects as a dedicated, non-superuser login that owns only the
  `minions_dev` and `minions_test` databases. Require password authentication
  (`scram-sha-256`) for it in `pg_hba.conf`.
- Its password lives in `config/database.secret.exs` (git-ignored, mode `0600`)
  or in `PGUSER`/`PGPASSWORD`.
- Linear API keys, OAuth tokens and client secrets are encrypted in the database
  with AES-GCM (AshCloak). The key is in `.local/vault.key` or `MINIONS_VAULT_KEY`,
  never in the database, so a database dump alone doesn't reveal them.
- Passwords are stored as bcrypt hashes.
- Everything else, including documents and workflow history, is stored in plain
  text. Anyone who can read the database can read it, and anyone who can write to
  it can change history. Treat database access as full access.

### The BEAM

**Role:** the Erlang virtual machine runs minions as one node with many
lightweight processes: the web server, one process per terminal connection,
background jobs, and periodic refreshes. A crash in one process is restarted by
its supervisor without taking down the rest.

- **Oban** runs background work from queues stored in Postgres, one job at a time
  per queue: GitHub sync, checkout scans, ticket refreshes, harness usage
  checks, and pull request assessments.
  Failed jobs retry with backoff.
- **erlexec** starts `tmux attach` for each browser terminal and streams it over a
  WebSocket.

**Security profile:**

- The node runs as your OS user, and so does everything it starts: tmux, agents,
  `git` and `gh`. Anything a minions user can do in a terminal, your account can
  do. This is the main reason not to expose minions beyond this machine.
- External commands are started with explicit argument lists rather than
  command strings, so values such as branch names and paths can't inject shell
  syntax. The one shell use is a fixed internal script that receives its values
  as separate arguments. Skill commands come only from skill definitions saved
  in Settings.
- Each agent session gets only its own GitHub token, through its environment
  (see [GitHub identities](#github-identities)).
- minions doesn't use distributed Erlang. Run with `mix phx.server`, the node
  opens no distribution port. If you build a release, its default is to start
  distribution with a cookie; turn that off (`RELEASE_DISTRIBUTION=none`) unless
  you need it.

### Elixir

**Role:** minions is written in Elixir. Each long-running piece (the terminal
bridge for one browser, the refresh loop, a job) is a supervised process, so a
failure is contained and restarted instead of crashing the server. Pattern
matching and `{:ok, ...}`/`{:error, ...}` results keep failure handling explicit.

**Security profile:**

- Code is compiled ahead of time; nothing from users is evaluated as Elixir.
  Skill argument templates are handled by minions' own small template parser
  (fields, workspace values and a fixed list of filters), not by `eval` or EEx.
- Configuration that holds secrets in production (`SECRET_KEY_BASE`,
  `TOKEN_SIGNING_SECRET`, the database password, `MINIONS_VAULT_KEY`) is read
  from the environment in `config/runtime.exs`. The literals in `config/dev.exs`
  and `config/test.exs` are for local development and tests only.

### Phoenix

**Role:** Phoenix is the web layer. It serves the React page, the sign-in screen
(a small LiveView) and the administrator's **Manage users** page, and handles:

- **RPC** at `/rpc/run`: plain HTTP POSTs that run one Ash action each. This is
  how the React app reads and changes everything.
- **WebSockets and Phoenix Channels** at `/agent-socket` for live terminals. Each
  open terminal joins a channel (`agent:<session>`); keystrokes flow up it and
  terminal output flows down it as soon as tmux produces it, with a short replay
  of recent output when you reconnect. Phoenix PubSub lets several processes
  watch the same session, and one browser at a time holds control.

**Security profile:**

- **Local only.** Every browser request passes a plug that rejects anything not
  from `127.0.0.1`/`::1` with a `localhost`-style host, and production binds to
  `127.0.0.1`. This also blocks pages on other sites that try to reach minions
  through DNS rebinding.
- **Signed-in users only.** The page and RPC require a session; **Manage users**
  also requires an administrator.
- **CSRF protection** on forms and on every RPC call, plus Phoenix's secure
  browser headers.
- **Channel connections are checked three times.** The WebSocket must come from
  this machine and from the `localhost` origin; it must carry a signed token,
  valid for 60 seconds, that names the session and its owner; and joining the
  channel re-checks that you still own the session and that it's still running.
- **Sign-out closes terminals.** Signing out, or being signed out for
  inactivity, disconnects all of that user's channel connections at once.
- **Idle sign-out** on the server as well as in the browser
  (see [Idle sign-out](#idle-sign-out)).
- Stopping a machine-wide tmux session from **Sessions** needs its own signed
  token, so the browser can't stop arbitrary sessions by name.
- Development-only tools (LiveDashboard, the mailbox preview, and AshAdmin for
  administrators) aren't included in production builds.

### Ash Framework

**Role:** every piece of data is an Ash resource with declared attributes,
actions and validations, backed by Postgres through AshPostgres. Business
operations are Ash actions, and AshTypescript generates the typed TypeScript
client the React app calls, so the browser can only call actions that are
explicitly exposed. Ash Authentication handles usernames, passwords and
sign-in tokens.

**Security profile:**

- Sign-in tokens are JWTs that are also stored in the database, so signing out or
  changing a password revokes them. Public registration is off.
- Validations run on the server for every action, whatever the browser sends:
  for example skill templates, idle-timeout limits and field formats.
- **Authorization is coarse.** Every RPC action requires a signed-in user.
  Beyond that, Ash policies restrict user accounts (only administrators create
  users or set passwords; you can edit only your own profile) and Linear
  connections (yours only), and the Sign-in limits require an administrator.
  Most other resources have no per-user policy, so any signed-in user can use
  any exposed action on them: tickets, checkouts, documents, skills, and the
  other settings (tmux, models, prompts, refresh). See
  [Known issues and caveats](#known-issues-and-caveats).

### React

**Role:** the dashboard is a single React app built with esbuild and served by
Phoenix. TanStack Query fetches and caches RPC data and refreshes it on a timer;
TanStack Table renders the lists; xterm.js draws terminals; Quill edits prompts,
documents and sample prompts.

**Security profile:**

- The browser holds no secrets: no GitHub or Linear tokens, and no database
  access. It sees only what RPC actions return; secrets are never included.
- The session cookie is set by Phoenix, and every RPC call sends the CSRF token.
- Rich text is stored as Quill's structured format (Delta), not HTML, and React
  escapes what it renders.
- Browser storage (`localStorage`) holds only conveniences: filters, layout,
  unsent instructions, and idle-activity timestamps. Clearing it loses nothing
  important.
- A terminal is a real shell on your machine. Anything typed or pasted into it,
  including by an agent, runs as your OS user.

## Security recommendations

- **Keep minions on this machine.** Do not change the localhost-only binding or put
  it behind a proxy that reaches other machines. Signed-in users get shells as
  your OS user.
- **Require password authentication or stronger on the Postgres server.**
  Configure `pg_hba.conf` so the minions login must authenticate with
  `scram-sha-256` (or certificates or another stronger method) for both Unix
  sockets and TCP, listed before any `trust` or `peer` rules. Supplying a
  password from minions does nothing if the server still lets connections in
  without one, and any local process could then read or change every ticket,
  document, setting and workflow record.
- **Keep the minions database login unprivileged.** It should own only
  `minions_dev` and `minions_test`, without superuser or create-database rights.
- **Protect the secrets on disk.** Keep `config/database.secret.exs`
  and everything in `.local/` readable only by you (`chmod 600`), out of Git, and backed up
  separately from the database.
- **Leave sign-up off.** Only administrators should create accounts; give each
  person their own, and keep `admin` for recovery.
- **Keep idle sign-out short.** The 30-minute default is a reasonable maximum for
  most people; raise the system maximum only if you need to.
- **Choose GitHub identities with care.** An agent can read its session's GitHub
  token, so give it an account whose access you'd give the agent.
- **Turn off Erlang distribution in releases** (`RELEASE_DISTRIBUTION=none`)
  unless you need it.

## Known issues and caveats

- **Documents are not private.** Every signed-in user can view, edit and delete
  every user's documents. Do not put anything in Documents that other users of
  this installation shouldn't see or change.
- **Most data is shared.** Tickets, checkouts, reservations, pull requests and
  workflow history are visible to all signed-in users, and the Sessions page
  lists every tmux session on the machine. Only Linear credentials, profile
  settings, and which terminals you can attach to are per user.
- **Most settings are shared and open to every user.** Any signed-in user can
  change skills, models, prompts, and the tmux and refresh settings, for everyone.
  Only user accounts and the Sign-in limits require an administrator.
- **History is not tamper-proof.** The workflow history is append-only in the
  app, but anyone with database access can change it.
- **The inbox sees only what the hooks report.** Claude Code's sandboxed
  network prompts never reach it. Codex reports nothing, and shows no error,
  until you approve its hooks in `/hooks`, and asks again if the minions
  directory moves. Closing an item doesn't tell minions the prompt was
  answered. See [Approving the hooks](#approving-the-hooks).
- **Sessions end on restart.** Restarting the machine kills tmux, so running
  agent sessions are marked interrupted and must be started again.
- **The encryption key is not recoverable.** Losing `.local/vault.key` makes
  saved Linear credentials unreadable; each user has to reconnect Linear.

## More detail

The repository [README](../README.md) lists configuration settings and the
checks to run before committing changes.
