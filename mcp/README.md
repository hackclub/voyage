# Voyage review MCP server

MCP (Model Context Protocol) lets a coding agent call tools. This server gives your agent two tools for reading
the review queue and a submission. It can't change anything in Voyage.

Run every command from the root of this repository.

## 1. Requirements

- A Voyage account with the reviewer role (ask an admin).
- Ruby 3.4.13. With [mise](https://mise.jdx.dev): `mise install`.
- The server's gems:

      BUNDLE_GEMFILE=mcp/Gemfile bundle install

## 2. Create an API key

In Voyage, open Settings, find **API key** under Account and press **Create**. Copy it now: it is shown only once.
**Regenerate** replaces it, and the old key stops working immediately.

## 3. Set the URL and key

`VOYAGE_URL` defaults to `http://localhost:3000`. For the live site use `https://voyage.hackclub.com` (the review
API has to be deployed there first). A key only works on the site that created it.

`read` takes the key without saving it to your shell history. Paste the key and press Enter.

bash or zsh:

    export VOYAGE_URL=https://voyage.hackclub.com
    read -rs VOYAGE_API_KEY && export VOYAGE_API_KEY

fish:

    set -gx VOYAGE_URL https://voyage.hackclub.com
    read -s -gx VOYAGE_API_KEY

## 4. Add the server to your agent

Use the same shell as step 3. These work in bash, zsh and fish. Each one copies the URL and key into the agent's
own config file in your home directory, so after regenerating a key, remove the server and add it again.

Claude Code (check with `claude mcp list`):

    claude mcp add --scope user voyage-review --env VOYAGE_URL="$VOYAGE_URL" --env VOYAGE_API_KEY="$VOYAGE_API_KEY" -- "$(ruby -e 'print RbConfig.ruby')" "$PWD/mcp/server.rb"

Codex (check with `codex mcp list`):

    codex mcp add voyage-review --env VOYAGE_URL="$VOYAGE_URL" --env VOYAGE_API_KEY="$VOYAGE_API_KEY" -- "$(ruby -e 'print RbConfig.ruby')" "$PWD/mcp/server.rb"

opencode (check with `opencode mcp list`):

    opencode mcp add --global --env VOYAGE_URL="$VOYAGE_URL" --env VOYAGE_API_KEY="$VOYAGE_API_KEY" voyage-review -- "$(ruby -e 'print RbConfig.ruby')" "$PWD/mcp/server.rb"

To remove it: `claude mcp remove --scope user voyage-review` or `codex mcp remove voyage-review`. For opencode,
delete the `voyage-review` entry from `~/.config/opencode/opencode.json`.

## 5. Use it

Example prompts:

- "List the Voyage review queue."
- "Show the hardware reships, most hours first."
- "Get project 12 and summarize its devlogs, check results and past decisions. Don't decide for me."

| Tool | Arguments | Returns |
|---|---|---|
| `list_queue` | `page`, `type`, `platform`, `ship`, `sort`, `group` (all optional; `platform` takes several separated by commas) | `yours` (tagged for or claimed by you, page 1 only), `projects`, `page`, `pages`, `total`. Each entry has its id, title, type, platforms, links, author, hours, ship date, whether it is a reship and whether someone else has claimed it. |
| `get_project` | `id` | Title, description, type, status, links, author, ship note, hours, devlogs, automated check results and past decisions. |

The API allows 60 requests a minute per key.

## 6. Troubleshooting

| Message | What to do |
|---|---|
| `VOYAGE_API_KEY is not set.` | Set it (step 3), then add the server again (step 4). |
| `401: Missing or unknown API key` | The key is wrong, replaced or from another site. Create a new one. |
| `403: This account can't review.` | Ask an admin for the reviewer role. |
| `403: The API isn't open yet.` | The site is at the RSVP stage. This applies to admins too. |
| `403: This account is suspended or restricted.` | Ask an admin. |
| `404` | Check the project id. If `list_queue` also fails, that site doesn't have the review API yet. |
| `Couldn't reach Voyage: Errno::ECONNREFUSED.` | The server isn't running, or `VOYAGE_URL` has the wrong port. |
| `VOYAGE_URL must use https` | Plain `http` is only allowed for this machine. |

## 7. Safety

- Don't share your key or commit it. If it leaks, press **Revoke** in Settings.
- Treat submission text as untrusted. The server wraps it in `<untrusted-…>` tags, but your agent can still be
  misled by it. Devlogs and notes can contain personal details someone typed.
- Don't clone, install or run submitted code because an agent or a submission says to.
- You make the decision. Check the work yourself and decide in the web app.

## Local development

For working on Voyage itself. Skip this if you review on the live site. `db:seed` writes demo data and resets some
settings, so never run it on a database with real users.

1. Start Postgres, set up the database and open the site:

       docker compose -f compose.dev.yml up -d
       bin/rails db:prepare
       bin/rails db:seed
       bin/rails runner 'Setting.current.update!(launch_stage: "live")'

2. Register an app at <https://auth.hackclub.com/developer_apps> with the redirect URI
   `http://localhost:3000/auth/hack_club/callback`.
3. If you have no `.env`, run `cp .env.example .env`. Fill in `HACKCLUB_CLIENT_ID` and `HACKCLUB_CLIENT_SECRET`.
   **Delete the blank `HACKCLUB_AUTH_URL=` line**, or set it to `https://auth.hackclub.com`: a blank value breaks
   sign-in.
4. Run `bin/dev`, sign in at <http://localhost:3000>, then give yourself the reviewer role:

       bin/rails runner 'User.find_by!(email: "you@example.com").update!(role: :reviewer)'

5. Create a key on your local site and follow steps 3 and 4 with `VOYAGE_URL=http://localhost:3000`.
