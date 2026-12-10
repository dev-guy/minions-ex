# minions

> [!WARNING]
> **Do not expose minions to the Internet.** Anyone signed in to minions gets
> live terminals on this machine through tmux and can run any command as the
> user running the Phoenix server. minions requires signing in (with Ash
> Authentication, which you can configure), but you decide whether that is
> protection enough. The server only accepts connections from this computer
> (`127.0.0.1` in `config/runtime.exs`). Keep it that way: don't bind it to
> another address, and don't put it behind a proxy or tunnel that reaches the
> Internet.

**The [user guide](docs/user-guide.md) covers what minions does, how to use
it, its architecture, and security recommendations.**

## Run locally

You need Elixir with Erlang/OTP, Node.js, PostgreSQL 16+, Git, the GitHub CLI,
tmux, and at least one of Claude Code, Codex CLI or the Antigravity CLI
(`agy`). `mix setup` also compiles a terminal helper, which needs `make`, a
C++17 compiler and a `SHELL` environment variable.

1. Create a PostgreSQL login that owns the `minions_dev` and `minions_test`
   databases and must authenticate with a password (`scram-sha-256` in
   `pg_hba.conf`). minions connects to `localhost:5499`.
2. Save its credentials:

   ```sh
   cp config/database.secret.exs.example config/database.secret.exs
   chmod 600 config/database.secret.exs
   ```

3. Install, create the administrator, and start the server:

   ```sh
   mix setup
   mix run priv/repo/seeds.exs   # prints the admin password once; save it
   mix phx.server
   ```

4. Open [localhost:4000](http://localhost:4000) and sign in as `admin`.
   To serve HTTPS instead, see [Optional: use HTTPS](#optional-use-https).

[Getting started](docs/user-guide.md#getting-started) in the user guide walks
through each step, creating your own account, and connecting Linear and GitHub.
[Linear](docs/user-guide.md#linear) covers API keys, the OAuth app and the
workspace for ticket links, set in **Settings → Linear**; [Skills](docs/user-guide.md#skills) covers adding skills, since
a new installation has none.

## Configuration

| Setting | Purpose |
| --- | --- |
| `PGUSER`, `PGPASSWORD` | Override the credentials in `config/database.secret.exs` |
| `PORT` | Server port (default `4000`) |
| `SECRET_KEY_BASE` | Generated in `.local/secret_key_base` on first start; signs browser sessions |
| `TOKEN_SIGNING_SECRET` | Generated in `.local/token_signing_secret`; signs sign-in tokens |
| `MINIONS_AGENT_NOTIFICATIONS` | Set to `false` to turn the [inbox](docs/user-guide.md#inbox) off for sessions started afterwards; any other value, or none, leaves it on |
| `MINIONS_AGENT_NOTIFICATIONS_DIR` | Moves the inbox's private spool and hook helper; keep it outside every repository |
| `MINIONS_VAULT_KEY` | Base64 32-byte key, generated in `.local/vault.key`; encrypts saved Linear credentials |

Keep `.local/` private (Git ignores it) and back up `vault.key` separately from
the database: losing it makes saved Linear credentials unreadable. Deleting a
signing secret signs everyone out.

## Optional: use HTTPS

minions serves plain HTTP at `http://localhost:4000` by default. Browsers
already treat `localhost` as secure, so HTTPS is optional. To use it, make a
certificate your browsers trust with
[mkcert](https://github.com/FiloSottile/mkcert):

```sh
brew install mkcert nss   # macOS; nss lets mkcert add its root to Firefox
# Debian/Ubuntu instead: sudo apt install mkcert libnss3-tools
mkcert -install           # once per machine; asks for your password
mkdir -p .local/tls
mkcert -cert-file .local/tls/localhost.pem \
  -key-file .local/tls/localhost-key.pem localhost 127.0.0.1 ::1
```

On Linux, Chrome and Firefox both keep their trusted roots in NSS, so install
`certutil` (`libnss3-tools` on Debian/Ubuntu, `nss-tools` on Fedora) before
`mkcert -install`. Homebrew on Linux also works with the `brew` line.

Restart the server. While both files exist in `.local/tls/`, minions serves
HTTPS only, at `https://localhost:4000`, and plain HTTP gets no answer. Delete
them and restart to go back to HTTP.

Before switching, know that:

- **The browser starts fresh.** Browsers keep local storage separately for
  `http://` and `https://`, so the Sessions list in the sidebar, saved filters,
  layout choices and session tab order start empty. You stay signed in.
- **mkcert's root key is powerful.** `mkcert -install` adds a root certificate
  authority to your system and browser trust stores. Its private key, in
  `mkcert -CAROOT`, can sign a certificate for any site, so never share it.
- **The certificate expires** in about two years. When the server won't start
  because of it, run the last command again and restart.
- **Some tools need mkcert's root.** Node.js programs, including Claude Code,
  use their own list of trusted certificates instead of the system's; see
  [Tidewave over HTTPS](#tidewave-over-https). `curl` on some systems needs
  `--cacert "$(mkcert -CAROOT)/rootCA.pem"`.

### Tidewave over HTTPS

[Tidewave](https://tidewave.ai) serves its MCP endpoint from the minions
server at `/tidewave/mcp`, so once minions serves HTTPS, an agent pointed at
`http://localhost:4000/tidewave/mcp` can no longer reach it. For Claude Code:

1. Point the MCP server at the HTTPS address:

   ```sh
   claude mcp remove tidewave -s local
   claude mcp add --transport http -s local tidewave https://localhost:4000/tidewave/mcp
   ```

2. Make Claude Code trust mkcert's root. Add this to your shell profile
   (`~/.zshrc` or `~/.bashrc`) so every new shell gets it:

   ```sh
   export NODE_EXTRA_CA_CERTS="$(mkcert -CAROOT)/rootCA.pem"
   ```

   Node reads it only when a process starts, so restart Claude Code after
   adding it. Claude sessions that minions starts don't read your shell
   profile: they get the environment of minions' own tmux server, which keeps
   the environment of the minions server that started it. Restart minions from
   a shell that has the variable, then end every minions session (or run
   `tmux -L minions-<hash> kill-server`, using the socket name described in
   [How minions uses tmux](docs/user-guide.md#how-minions-uses-tmux)) so the
   next session starts a new tmux server.

3. Run `claude mcp get tidewave` and check that it says **Connected**.

Don't use `NODE_TLS_REJECT_UNAUTHORIZED=0` instead: it turns off certificate
checking for every connection Claude Code makes, not just this one.

To go back to HTTP, delete the certificate files and point the MCP server at
`http://localhost:4000/tidewave/mcp` again.

## Development

Run these before committing:

```sh
mix precommit             # compile with warnings as errors, format, test
mix ash.codegen --check   # no pending Ash migrations or generated code
cd assets && npm run typecheck
```

Use `mix ash.migrate` (not `mix ecto.migrate`) for migrations. `AGENTS.md` has
the coding conventions for this repository.

### Updating AGENTS.md

Most of `AGENTS.md` is generated from the usage rules that dependencies ship
(Phoenix, Ash, and so on). The `usage_rules` function in `mix.exs` lists which
packages are included. Regenerate the file after updating dependencies or
changing that list:

```sh
mix usage_rules.sync --yes     # rewrite AGENTS.md from the installed dependencies
mix usage_rules.sync --check   # exits 1 if AGENTS.md is out of date, without writing
```

The sync only rewrites the part between the `<!-- usage-rules-start -->` and
`<!-- usage-rules-end -->` comments. Write project-specific guidelines above
that block; edits inside it are overwritten.

## Why

The [ultimate goal of minions](https://terrislinenbach.medium.com/teaching-codex-to-run-my-development-workflow-48bf26412963) is for it to be used by an AI software development manager. Humans should use more of their time to talk to other humans and discover novel ways to improve their lives.
