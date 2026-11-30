# M8 plan: the agent API (CLI + MCP, remote, bulk import)

Branch `m8` from `m7`. PLAN §7, §20 items 1–4 and 8, §21 "Then M8". The lead's working decisions, proposed as M8-n; they
go into PLAN §15i when the milestone closes. Two Opus agents build it:

- **m8-a** (local): the shared tool layer in BitKit, the Mac app's socket server, the `bit` CLI and the local MCP server,
  bulk import, tests.
- **m8-b** (remote): agent tokens, the Worker's agent API and its remote MCP endpoint, Settings ▸ Agents on both apps,
  the two-device test.

Both build against the tool contract below; neither changes it without saying so in its results file.

## Principles

- Agents never touch the database or the op log directly: every write goes through the store (outbox, HLC) on a device,
  or through the Worker writing ops as a device of its own. An agent edit syncs and merges like an edit of yours.
- Every agent write keeps a revision with reason `agent` (and the agent's name) before it changes a body, so Revert To
  undoes it; the revision syncs (M3-17) when made by a device. Read-only unless a token or the local socket grants writes.
- Text in and out is bit's markdown: `[[Title|p:id]]` links, `@ISO` dates, front matter for properties (M6-7).
- Nothing in the app's UI changes for agent writes: no badges, no notifications (§0.3). The page's revision list shows
  "Agent: <name>" like other reasons.

## The tool contract (local and remote use the same names, arguments and results; JSON)

| Tool | Arguments | Result |
|---|---|---|
| `search` | `query` (bit's search syntax, `#tags` too), `limit` (default 20) | `[{id, title, path, snippet, kind, updated}]` |
| `read_page` | `id` or `title`; `format`: `markdown` (front matter + body, default) or `json` | `{id, title, path, kind, parentId, props, body, markdown, updated}` |
| `list_tree` | `parentId` (default top), `depth` (default 1, max 5) | `[{id, title, kind, children?}]` (no collection rows, M4-22) |
| `create_page` | `title` or `markdown` (front matter read, M6-7), `parentId`, `kind` (`note` / `collection`) | `{id, title}` |
| `update_page` | `id`; one of `body` (whole new body; merged against `baseUpdated` when given, else replaces), `append` (lines added at the end), `replace` (`{find, with}`, first match, fails when not found) | `{id, updated, merged}` |
| `set_property` | `id`, `name`, `value` (typed by the registry or the collection column; `null` removes) | `{id, props}` |
| `query_collection` | `id`, `view` (id or name, default the first), or `filters`/`sort` like a view | `{columns, rows: [{id, title, props}]}` |
| `append_daily` | `text`, `date` (ISO, default today) | `{id, date}` |
| `list_tags` | | `[{tag, count}]` |
| `import` | `files: [{path, markdown}]` and `attachments: [{path, base64}]` (remote: base64; local CLI: paths), `parentId`, `dryRun` | per file: `{path, id?, title, props, links: {resolved, unresolved}, attachments}` |
| `export` | `id` (a tree) or nothing (everything) | local: a zip path; remote: not offered |

Errors: `{error: {code, message}}` with codes `not_found`, `ambiguous` (a title matching several pages: the candidates
listed), `read_only`, `invalid`, `conflict`.

**Bulk import (M8-6).** `import` takes many files in one call: their front matter becomes properties (M6-7), folders
become parent pages (a folder with a same-named `.md` uses its text), Obsidian `[[Title]]`, `[[Title|alias]]`,
`[[Title#Heading]]` and Notion's `Title <32 hex>.md` names resolve to the imported pages (`[[Title|p:id]]`, heading links per
M7-1), image and PDF embeds (`![[a.png]]`, `![](a.png)`) become blobs, a CSV next to a Notion database folder becomes a
collection with its columns. `dryRun` reports everything without writing. Re-importing the same file path is skipped
(the source path is kept in a hidden property `source`), so an agent can resume a migration.

## Proposed decisions

**M8-1 Local transport.** The Mac app listens on a Unix socket (`~/Library/Application Support/bit/agent.sock`, mode
0600) with newline-delimited JSON-RPC 2.0, one request per tool call. The `bit` command-line tool ships inside the app
(`bit.app/Contents/Helpers/bit`, a small Swift executable linking BitKit; Settings ▸ General has Install Command Line
Tool…, which links it into `/usr/local/bin` or `~/.local/bin`). `bit <tool> --arg value` prints JSON (or `--text` for a
readable form); `bit mcp` speaks MCP over stdio (tools/list, tools/call) for agent hosts. When the app isn't running, reads
open the database read-only (WAL makes this safe); writes start the app in the background (no window, no focus) and wait
for its socket.

**M8-2 Writes as an agent.** Each socket client names itself (`--agent claude-code`); its writes are ops with the device
id `agent-<name>` and a revision "agent: <name>" before a body changes. Body replaces with `baseUpdated` go through the
paragraph merge (M1-8) against the body at that time, so an agent never overwrites what you typed since it read.

**M8-3 Remote auth: agent tokens, not Access service tokens (changes §6 C).** A token is minted in Settings ▸ Agents
(name, Read only / Read and write), shown once, stored hashed in the Vault next to device tokens, revocable there;
agent tokens never hold back compaction. Why: Access service tokens need Access changes through the browser for each
agent and give no per-agent scope; the Worker already verifies bearer tokens for devices. Access keeps guarding
`/api/auth/*` only.

**M8-4 Remote API.** `POST /api/agent/<tool>` (JSON in, JSON out) and an MCP endpoint `POST /mcp` (Streamable HTTP,
stateless) on the Worker, both with `Authorization: Bearer <agent token>`. Reads come from the snapshot. Writes are ops
the Worker sequences as the agent's own device (HLC from the Worker's clock; an `append_daily` or `append` reads the
snapshot body and writes the new whole body), so devices merge them like any remote edit (M2: 3-way with `syncedBody`).
The Worker doesn't render share pages or parse markdown beyond what the tools need (front matter, links by title); what
it can't do (export, attachments over 10 MB) returns `invalid`. Rate limit: 60 writes a minute per token. **Needs a
Worker deploy** (the owner's OK) and nothing in Access.

**M8-5 Agent revisions.** Remote writes carry a `revision` op (reason `agent`, the token's name) with the body before
the change, so every device's Revert To can undo an agent edit (M3-17's entity, reason added to the whitelist).

**M8-6 Bulk import** as above, the same code locally (BitKit) and through the CLI; remotely `import` handles up to 200
files and 50 MB per call.

**M8-8 Shared fixtures.** The import and front-matter behavior is pinned by fixtures in `Packages/BitKit/Tests/Fixtures/agent/`
(an Obsidian vault and a Notion export in miniature, with expected results as JSON) that both the Swift tests and the
Worker's test script read, so the local and remote `import` agree.

**M8-9 M7 follow-ups in this batch.** m8-a: `tools/shot.sh` takes a process id (the owner's real bit.app may be running; never
capture it). m8-b (iPhone): edits through the shared `replaceBlock` path no longer empty UIKit's undo stack (tables, Delete
Table, Change View, Remove Collection View, image moves and widths) (test the undo by hand on the Simulator); a heading
link scrolls to the heading without bringing up the keyboard (M7-20); the page-link sheet finds pages for a query with `#`.

**M8-7 Tests.** CLI and MCP round trips against a scratch store (create, read, update with a stale base merging, append
daily, set property, query a collection, import dry run and real); the Worker's agent routes with a scratch vault
(`wrangler dev`): a remote write applied once on two engine instances (the existing two-device engine tests), an agent
token can't write when read-only, a revoked token is refused.

## Out of scope

App Intents, Shortcuts, Spotlight (§0.6); a share extension (Q54 allows one; proposed for after M9 if wanted); OAuth for
third-party MCP clients (bearer tokens only).
