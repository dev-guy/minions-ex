# minions

> [!WARNING]
> **Do not run minions on the Internet.** This application gives signed-in users live terminals
> on this machine through tmux, so anyone with access can run commands as the
> user running the Phoenix server. minions requires authenticated users (via Ash Authentication, which you
> can configure), but whether those defenses are enough is your call. By default
> the server only accepts requests from this computer; do not change that or put
> it behind a proxy that reaches the Internet.

**The [user guide](docs/user-guide.md) covers what minions does, how to use
it, its architecture, and security recommendations.**

## Run locally

You need Elixir with Erlang/OTP, Node.js, PostgreSQL 16+, Git, the GitHub CLI,
tmux, and Codex CLI or Claude Code. `mix setup` also compiles a terminal helper,
which needs `make`, a C++17 compiler and a `SHELL` environment variable.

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
| `MINIONS_VAULT_KEY` | Base64 32-byte key, generated in `.local/vault.key`; encrypts saved Linear credentials |

Keep `.local/` private (Git ignores it) and back up `vault.key` separately from
the database: losing it makes saved Linear credentials unreadable. Deleting a
signing secret signs everyone out.

## Development

Run these before committing:

```sh
mix precommit             # compile with warnings as errors, format, test
mix ash.codegen --check   # no pending Ash migrations or generated code
cd assets && npm run typecheck
```

Use `mix ash.migrate` (not `mix ecto.migrate`) for migrations. `AGENTS.md` has
the coding conventions for this repository.

## Why

The goal of this project is to be a tool for a robot coordinator. I’m currently the supervisor. A lot of what I do can be automated. I’m hoping to free myself up to do product management and design. https://terrislinenbach.medium.com/teaching-codex-to-run-my-development-workflow-48bf26412963
