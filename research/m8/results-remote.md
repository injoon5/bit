# M8 results, remote half (m8-b)

Branch `m8-b` (from `m8` at 77bb820; m8-a merged in, last at its final head aefc0e7, merge 8408a37). Agent tokens, the Worker's agent API and
remote MCP, the import on the Worker, the remote tests, Settings ▸ Agents on both apps, the iPhone fixes
of M8-9. **Nothing is deployed**: the Worker needs the owner's OK (below). Nothing changes in Access.

## Tally

| Item | State |
|---|---|
| M8-3 agent tokens (mint, list, revoke; hashed; never in compaction; refused at once) | Done, feature `agents` |
| M8-4 `POST /api/agent/<tool>` and `POST /mcp` (Streamable HTTP, stateless JSON-RPC) | Done: every contract tool but `export` (refused remotely as planned) |
| M8-4 writes as `agent-<name>`, Worker HLC, whole-field values like the apps | Done |
| M8-5 a `revision` (reason `agent`, the agent's device) before each body change | Done |
| M8-4 `read_only`, 60 writes a minute per token, import ≤ 200 files / 50 MB | Done |
| M8-6 `import` on the Worker by the fixtures' RULES.md | Done: both fixtures match `expected.json` (answer, pages, blobs) |
| M8-7 Worker test script against `wrangler dev` | Done: `Server/test/agent-api.mjs`, 79 checks pass |
| M8-7 a remote write applied once on two devices | Done: `AgentRemoteTests` (opt-in, against `wrangler dev`); fails without its fix |
| Settings ▸ Agents (both apps) | Done; iPhone checked by hand on the Simulator; Mac pane screenshotted |
| M8-9 (a) block edits keep UIKit's undo history | Done, checked by hand and by a hook |
| M8-9 (b) heading link scrolls without the keyboard | Done, checked by hand and by a hook |
| M8-9 (c) page-link sheet finds titles with `#` | Done, checked by a hook |
| Found on the way: Settings ▸ Devices' Remove confirmation was copied onto every row | Fixed with Agents' |

Commits: f7f1a77, f48ef6e, 87dc315 and its test fix (Worker), 4fe5f88 (engine test), bc63776, a695a2c,
03e3ec8 (Settings), 267b37f (iPhone), this file; merges abec1d4, 5037312, 8408a37.

## The API

Everything takes `Authorization: Bearer <agent token>`. Agent tokens start `bit_agent_` and are 256 random
bits; the Vault keeps their SHA-256 only. A device token is refused by the agent routes, an agent token by
every device route (`/api/sync`, `/api/ops`, `/api/agents`…). Access still covers only `/api/auth/*`.

| Route | Who | What |
|---|---|---|
| `POST /api/agents` `{name, scope: "read"\|"write"}` | device token | `201 {id, token, name, scope}`: the token, once |
| `GET /api/agents` | device token | `{agents: [{id, name, scope, createdAt, lastUsed}]}` (ms; never a token) |
| `DELETE /api/agents/<id>` | device token | `204`; the next call with it is `401` |
| `POST /api/agent/<tool>` | agent token | the tool's JSON arguments in, its result out |
| `POST /mcp` | agent token | MCP over Streamable HTTP, stateless: `initialize`, `ping`, `tools/list`, `tools/call`; notifications `202`; `GET` `405` |

Errors are `{error: {code, message, candidates?}}`, with HTTP status `not_found` 404, `ambiguous` 409
(candidates `[{id, title, path}]`), `read_only` 403, `invalid` 400, `conflict` 409, plus two the contract
didn't list: `unauthorized` 401 (no, unknown or revoked token; `WWW-Authenticate: Bearer`) and
`rate_limited` 429. Over MCP a tool error is a result with `isError: true` and the same JSON as text.

```sh
B=https://bit.ij5.dev   # (all of this was run against http://127.0.0.1:8787)
T=bit_agent_…           # Settings ▸ Agents ▸ New Agent Token…

curl -s -X POST $B/api/agent/append_daily -H "Authorization: Bearer $T" \
  -d '{"text":"- [ ] Call the plumber","date":"2026-12-01"}'
# {"id":"3de29769-8cfd-5f1a-8d2e-f539ad109da3","date":"2026-12-01","updated":"2026-11-30T03:49:25.780Z"}

curl -s -X POST $B/api/agent/search -H "Authorization: Bearer $T" -d '{"query":"plumber"}'
# [{"id":"3de2…","title":"Tuesday, December 1","path":"Tuesday, December 1","snippet":"- [ ] Call the plumber","kind":"daily","updated":"…"}]

curl -s -X POST $B/api/agent/read_page -H "Authorization: Bearer $T" -d '{"title":"2026-12-01","format":"json"}'
# {"id":"3de2…","title":"Tuesday, December 1","path":"Tuesday, December 1","kind":"daily","parentId":null,"props":{},
#  "updated":"2026-11-30T03:49:25.780Z","date":"2026-12-01","body":"# Tuesday, December 1\n\n- [ ] Call the plumber\n"}

curl -s -X POST $B/api/agent/update_page -H "Authorization: Bearer $T" \
  -d '{"id":"3de2…","body":"# Tuesday, December 1\n\n- [x] Call the plumber\n","baseUpdated":"2026-11-30T03:49:25.780Z"}'
# {"id":"3de2…","updated":"…","merged":false}

curl -s -X POST $B/api/agent/read_page -H "Authorization: Bearer $T" -d '{"id":"nope"}'
# {"error":{"code":"not_found","message":"No page with id nope."}}

curl -s -X POST $B/mcp -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tags","arguments":{}}}'
# {"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"[{\"tag\":\"Fiction\",\"count\":3}, …]"}]}}
```

### Connecting an agent host

Claude Code:

```sh
claude mcp add --transport http bit https://bit.ij5.dev/mcp --header "Authorization: Bearer bit_agent_XXXXXXXX"
```

or in a project's `.mcp.json` (the token from the environment, not the file):

```json
{
  "mcpServers": {
    "bit": {
      "type": "http",
      "url": "https://bit.ij5.dev/mcp",
      "headers": { "Authorization": "Bearer ${BIT_AGENT_TOKEN}" }
    }
  }
}
```

Any host that speaks MCP's Streamable HTTP with a custom header works the same way. Hosts that only do
OAuth for remote servers can't connect (OAuth stays out of scope, plan).

## How the Worker writes (so devices apply agent ops exactly like another device's)

- Tools run inside the Vault (one RPC per call: auth, the rate limit, reads, writes), on the snapshot
  (`entities`, pages not deleted for good), so a call sees one state and its ops are sequenced together and
  broadcast to every connected device.
- Ops carry `device: agent-<slug>` (the token's name, lowercased, letters, digits, `-` and `_`, as
  `Agent.cleanName` in m8-a's layer), an `opId` UUID, and an HLC `<ms>-<counter>-agent-<slug>` taken from
  the Worker's clock and **at least a millisecond past every clock of the page it writes**: a device whose
  clock runs ahead must not make an agent's later edit lose LWW, and every version of a page gets an
  `updated` of its own. `AgentRemoteTests` pins the first (a device ten minutes ahead takes the agent's
  edit; without the rule it doesn't), the script the second.
- A create carries every synced field, as `Page.syncFields()` does on a new page (nulls included,
  `pinned: false`, `createdAt` in ms, `props.<key>: {type, value}`); edits carry only the changed fields.
  Ids are UUIDv7; a daily note's is the UUIDv5 of `daily-<date>` (`PageID.daily`, ported byte for byte; the
  engine test and the device it ran on agree); sort keys are `FractionalIndex.between(last, nil)` (ported);
  bodies go through `PageText.normalizedBody` (ported: the `# ` title rule, NFC).
- A body change is preceded, in the same call and the same HLC, by a `revision` op
  `{pageId, body (the old one), at, reason: "agent", device: "agent-<slug>"}` (M8-5). m8-a's
  `Revision.Reason.agent` names it "Agent: <name>" in the apps. A merge the owner's text wins also keeps the
  agent's losing text as a `conflict` revision (as m8-a does locally).
- `update_page` with `baseUpdated`: `updated` is the body clock's wall time, ISO 8601 UTC with
  milliseconds (m8-a's format). Equal to the page's `updated`: the change applies. Older: the base is the
  body the op log had then (the newest body op at or before it), merged per paragraph with **the owner's
  text winning** a conflict (M8-2, m8-a's choice); if compaction already removed it, `conflict` ("read it
  again"). If the log has two versions of the page in that one millisecond (only a device clock running
  ahead can do that now), it can't know which the agent read: `conflict`. Never a blind overwrite (the
  lead's rule). This is safer than the local layer's in-memory bases: a Worker restart loses nothing.
- `append` and `append_daily` read the snapshot body and write the whole new body, as the plan says.

## Tests

### `Server/test/agent-api.mjs` (79 checks)

```sh
cd Server && npx wrangler dev --port 8787        # .dev.vars: DEV_AUTH=1, ACCESS_TEAM_DOMAIN=, ACCESS_AUD=
node test/agent-api.mjs                          # BIT_FIXTURES=<dir> to read another copy of the fixtures
```

It signs a scratch device in (DEV_AUTH), mints a read, a write, a "Burst" and an "Importer" token, opens a
device WebSocket, then: health lists `agents`; minting needs a device token; an agent token can't mint or
use sync routes; a device token can't call the agent API; the list never shows tokens; create_page by title
and from markdown (typed front matter: Tags, number, date, URL), read_page by id, title (any case), a
`[[Title|p:id]]` id, `format: json`; ambiguous (candidates) and not_found; search by words, `#tag` (Tags
property and inline), property values; list_tree depth 2 and a collection's `rows` count; list_tags;
update_page append, replace, replace-not-found, body with a stale `baseUpdated` (merged), exactly one change;
a device clock ten minutes ahead (a pushed op): the agent's append gets an `updated` of its own and a stale
`baseUpdated` still merges (fails with the agent's HLC at the page's millisecond); two device versions in
one millisecond: `conflict`;
set_property typed by an existing property, inferred checkbox, null removes, a non-number refused;
query_collection default view, filters, sort; append_daily from the template and onto the same day; export
refused; **the device socket receives the agent's ops with its own HLC, and a revision (reason agent, the
body before) precedes each body change**; MCP initialize, a notification (202), tools/list (the ten tools,
JSON schemas), tools/call (text and structuredContent), a tool error (`isError`, read_only), no token (401),
a foreign `Origin` (403); a read token can't write but may dry-run an import; 59 writes pass and the 60th
write in the minute is 429 (the token's first write was the create), reads aren't limited; revoke (204),
the token refused at once (401) and gone from the list; then for `obsidian` and `notion`: a dry run (no ids,
no pages, the answer equals `expected.json`'s with `dryRun: true`), the real import (its answer equals
`expected.json`'s with ids written `{source}`), the pages read back from the snapshot equal
`expected.pages` (tree order, bodies with `p:{source}` links and `blob:` hashes, props in the op encoding
with `_source`, columns), every blob in R2 with its size and type, and a second import skips every path.
The last run, on a fresh vault, against m8-a's final `expected.json` (8408a37): `79 checks passed`.

The comparison needs a vault that hasn't imported the fixtures (`_source` is vault-wide, RULES.md); on a
reused vault the script says so and skips it.

### `AgentRemoteTests` (BitKit, Swift Testing, opt-in)

```sh
cd Packages/BitKit && BIT_WRANGLER=http://127.0.0.1:8787 swift test --filter AgentRemoteTests
```

Two stores with real sync engines (`HTTPSyncTransport`) signed in to `wrangler dev`; the Mac's store
reopened with its clock 10 minutes ahead. The Mac creates "# Plan\none\ntwo\nthree"; both sync. The phone
goes offline and edits "three"; the Mac edits "one". An agent (a real token) reads the page and rewrites
"two" with `baseUpdated`. The Mac takes the agent's edit on its own; then the phone comes back and merges
it with its unsent edit: both end at `ONE (mac) / two, said the agent / THREE (phone)`. Each has exactly one
`agent` revision whose body is the text before the agent's edit; the Worker logged one agent body op; a
re-bootstrap (lastSeq 0) applies nothing twice. Without `BIT_WRANGLER` the suite is skipped (68 + m8-a's
tests run as before).

Fails without its fix: with the Worker's HLC rule taken out (the agent stamping plain `Date.now()`), the
Mac keeps its own body ("Expectation failed: mac.store.page(page.id)?.body == …two, said the agent…").
Without the revision op the revision count fails. (The first version passed without the fix: the phone's
merge re-sent the agent's text with a newer clock and hid it; the check on the Mac alone came from that.)

### Builds

At 8408a37: `npx tsc --noEmit` clean; BitMac and BitiOS Release build; `swift test`: 74 tests, all pass
**with `manual.pdf` present** (see "For the lead"); `AgentRemoteTests` passes against `wrangler dev`.

## Settings ▸ Agents

Shared SwiftUI (`Apps/Shared/SettingsView.swift`): the account's tokens (name; "Read only" / "Read and
write", "used 3 minutes ago" / "never used"), a red Revoke on each row that asks "Revoke “Claude Code”?"
("Agents using this token can no longer reach your notes."), and New Agent Token…: a Name field and Access
(Read Only / Read and Write, default Read and Write), Create; then the token once, monospaced and selectable,
with Copy Token, "This is the only time the token is shown…", and Connect an Agent: MCP Server
`<server>/mcp` and `Authorization: Bearer <token>`. Shown only when signed in and `GET /api/health` lists
`agents`.

- iPhone: an "Agents" row under Sync opens the list (a drill-in, like Settings). Checked by hand on the
  iPhone 17 Simulator against `wrangler dev`: the list (screenshot `remote-shots/iphone-agents.png`), New
  Agent Token… → Create → the token sheet (`iphone-agent-token.png`; a revoked scratch token), Revoke with
  its confirmation on that row (`iphone-revoke.png`), the row gone, and the Worker then answering that token
  with 401.
- Mac: an Agents pane (symbol `key`) in the Settings window's toolbar, inserted when the server lists the
  feature (checked at open, on sign in or out, and when the window becomes key), removed otherwise; a last
  pane of Agents reopens there once confirmed. Screenshot `remote-shots/mac-agents.png` (`tools/shot.sh`
  on my own background instance, a scratch store signed in to `wrangler dev`; the window wasn't key, so the
  Revoke tint is dimmed). Making a token on the Mac wasn't clicked through (no HID events); it is the same
  SwiftUI as the iPhone's, which was.
- Bug found by hand: the first version hung the new-token `.sheet` and the Revoke dialog on the Section;
  a Form copies a Section's modifiers onto every row, so one sheet per token tried to present and UIKit
  took Settings down. Now the sheet hangs on the New Agent Token… row and each dialog on its own Revoke
  button (iOS 27 points the dialog at the view it hangs on). Settings ▸ Devices' Remove had the same
  construction (since M5); fixed the same way.

## iPhone fixes (M8-9)

**(a) Undo after block edits.** Cause: `replaceBlock` edited `engine.storage` directly (M3-10's way around
smart dashes) and registered its own undo; UIKit drops its whole text undo stack when the storage changes
behind it, so typing before a table edit couldn't be undone. Now `replaceBlock` goes through UIKit's
`replace(_:withText:)` in one undo group with the action name. UIKit still does what M3-10 saw, on iOS 27.3:
while the text view isn't first responder (the table cell or sheet has the focus) it rewrites the inserted
`| --- | --- |` as `| — | — |`, smart dashes off or not. So after the replace, the landed text is compared
with what was meant and put back with a second `replace` inside the same group (and, if UIKit changed it
again, the storage as before, correct text over history). This covers table cells, Delete Table, Change
View, Remove Collection View and the model's image move and width (all through `replaceBlock`).

- Hook `-BitShow blockundo` (on "Table undo"): `typed true, table edited true, separator kept true, fixups 1
  (UIKit wrote "| App | Notes |\n| — | — |…"), undo “Undo Edit Table”` / `undo 1: cell back true, typing
  still there true, next undo “Undo Typing”` / `undo 2: typing gone true, can undo false` / `redo 2: both
  back true` / `saved body clean true`.
- By hand on the Simulator: typed " typed by hand" after the intro line, tapped the 1,240 cell, typed 999,
  tapped back into the text (cell saved: 999), three-finger tap → Undo: the cell is 1,240 again and Undo
  stays enabled → Undo: the typing goes back (agent-device types a key at a time, so UIKit keeps a step per
  key; before the fix no step at all was left). Redo was enabled throughout.

**(b) Heading links.** `revealHeading` on iPhone only scrolls the heading into view (the caret moves there
only if the text is already being edited); the Mac still puts the caret there (M7-20). Hook
`-BitShow headinglink`: opened from another page at "Far below": offset 1589, keyboard down; a same-page
link: offset 2395 (the page's end), keyboard down. By hand: tapped "Far below" in "Heading test": scrolled to
the heading, `keyboard status`: not visible (`remote-shots/iphone-heading-link.png`).

**(c) `#` in the page-link sheet.** M7-13 made `[[Page#` mean headings everywhere, including the page-link
property picker, where a heading can't be picked: "C#" listed nothing. `Completion.items` takes
`headings: false` there, so `#` is part of the title. Hook `-BitShow pagelinkhash`: `results for C#:
["C# notes"]`, `sheet rows 1`.

## Proposed decisions (beyond the plan)

| # | Decision | Why |
|---|---|---|
| M8b-1 | Agent tokens are `bit_agent_` + 32 random bytes (base64url), SHA-256 at rest, a separate `agents` table; no expiry | Recognizable by secret scanners; a device token can never pass as one or the reverse |
| M8b-2 | Two error codes beyond the contract: `unauthorized` (401) and `rate_limited` (429); HTTP status per code | An agent can tell "token gone" and "slow down" from tool errors |
| M8b-3 | The Worker's HLC is at least a millisecond past every clock of the page it writes | A device clock running ahead can't make an agent's edit lose, and each version has its own `updated` (tested) |
| M8b-4 | `baseUpdated` merges against the op log's body at that time; compacted away, or two versions in that millisecond → `conflict` | The log keeps what was read until compaction; never a blind overwrite |
| M8b-5 | Remote `append_daily` without `date`: today in the caller's time zone (Cloudflare's guess from its address), else UTC; a new daily note's title is English (the Worker has no language) | Agents should pass `date`; a device's own title wins when both make the day (merge) |
| M8b-6 | Remote search is a plain case-insensitive match (every word in the title, body or a property's "Name: value"; `#tag` inline or Tags, `#a` finds `#a/b`), title hits first, then newest; no Korean spacing or 초성 matching | No FTS on the server (plan); the local search keeps those |
| M8b-7 | `query_collection`'s `overdue` treats a row as done when a Status select is "Done" or a checkbox named Done is checked | The apps' `canMarkDone`/`isDone` rule, approximated |
| M8b-8 | Import's attachments are decoded, hashed and stored in R2 by the Worker before the Vault's call (images and PDFs only; others stay names in the text); requests up to 80 MB (50 MB of files as base64) | A Durable Object RPC shouldn't carry tens of MB |
| M8b-9 | `/mcp` is stateless (no sessions, no SSE; `GET` 405), refuses a foreign `Origin`, offers `readOnlyHint` per tool, answers the client's protocol version among 2024-11-05…2025-11-25 | The plan's "stateless"; DNS-rebinding guard the spec asks for |
| M8b-10 | Settings ▸ Agents: a Mac pane only while available; on iPhone a row under Sync that opens the list; Access defaults to Read and Write | The Settings window's panes are places; iPhone Settings drills in. Most agents are there to write |
| M8b-11 | `replaceBlock` on iPhone goes through UIKit and repairs what UIKit rewrites | Keeps the text's undo history (M8-9) without M3-10's em dashes |
| M8b-12 | A dialog or sheet in a Settings form hangs on one row, never on a Section | A Form copies Section modifiers onto every row |

## Risks

- **The token is the key to the vault.** Anyone holding a write token can read and change every note until
  it's revoked; tokens don't expire, and there's no per-page scope. The routes are on the open internet by
  design (M8-3: not behind Access), guarded by 256-bit tokens; revocation is immediate (every call checks
  the hash in the Vault). Tokens live in agent hosts' config files: the docs above use an environment
  variable. Worth considering later: an expiry or "last used" alerts in Settings (it shows last used now).
- **Every call reads the whole snapshot** inside the Vault (JSON-parses every live page) to answer it. Fine
  for one person's vault (thousands of pages); a very large vault makes each call slower. Reads aren't rate
  limited.
- **What the Worker can't do:** export (local only); Korean-aware search; the system-language daily title;
  render anything; attachments over 50 MB; daily notes in the owner's own time zone unless `date` is given;
  anything with the owner's local registry beyond what the snapshot shows (types come from the snapshot,
  so they match the devices).
- `update_page` merges against the op log: after compaction (all devices acked past the edit) a stale
  `baseUpdated` is a `conflict`, never a silent overwrite. A device clock running ahead keeps that page's
  `updated` ahead of real time until the wall clock catches up (harmless, but odd to read).
- Agent ops count against nothing in compaction (agents aren't devices); a revoked token's ops stay.
- The iPhone repair of UIKit's em dashes is a second `replace` in the same undo group; if a future UIKit
  rewrites the second one too, the storage fallback keeps the text right but loses UIKit's history again
  for that edit (logged as `replacementFixups` by the hook).

## For the lead

- **`manual.pdf` isn't in git.** m8-a's `obsidian` fixture embeds `attachments/manual.pdf`, but `.gitignore`
  has `*.pdf` (only `research/**/*.pdf` is excepted), so the commit lacks it and m8-a's `AgentTests` fail
  in any fresh checkout (it passes in m8-a's worktree, which has the file; with the file copied in, all 73
  tests pass here). Needs `!Packages/BitKit/Tests/Fixtures/**/*.pdf` and the file committed (m8-a's
  fixture). My Worker test reads the fixtures with `BIT_FIXTURES=<m8-a's folder>` for that reason.
- No `validate.ts` change was needed (m8-a agrees): revision `reason` is any string of at most 40
  characters, and the Worker writes `agent` and `conflict`.
- **Needs the deploy** (owner's OK): the Worker (`agents` feature, the `agents` table, the routes). It only
  adds routes and a feature; M7 apps send nothing it newly refuses, and they don't offer Agents (no
  feature, no UI). Nothing in Access, no new bindings or secrets.
- Contract notes, all aligned with m8-a's layer: `import` answers `{dryRun, created, skipped, files}` (the
  RULES.md shape); `query_collection` accepts `property` (m8-a's) and `key` in filters and sort and answers
  `{columns, view, rows}`; `read_page` adds `date` (daily) and `columns`/`views` (collections); titles in
  results are display titles ("Untitled"); ids may be `p:<id>` or a `[[Title|p:id]]` link.
- The lead's contract list is matched: `_source`; `conflict` instead of an overwrite; ISO `updated` with
  ms; `conflicts`; `date`/`columns`/`views`; `rows`; `{property, op, value}`; the import answer; writes
  named by the token.
- A slip of mine, no harm done: early on I appended a `mac-app` claim while m8-a held it and ran one
  background `-BitSnapshot` of my own scratch instance before noticing; I removed my line at once and
  waited for the release after that.
- Scratch only: everything ran against `wrangler dev` with a scratch vault in my scratchpad and scratch
  stores (`m8b-checks.sqlite` on the Simulator, one Mac scratch store); the Simulator lock is released.
