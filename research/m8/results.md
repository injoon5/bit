# M8 results (the agent API), 2026-11-30

Machine: macOS 27.3, Xcode 27.3 beta 2, iPhone 17 Simulator (iOS 27.3).
Branch `m8` (from `m7`), from `m8-a` (the local side: tool layer, socket, `bit` CLI, MCP over stdio, bulk import, the
GitHub-style diff, stable Mac signing; Opus) and `m8-b` (the remote side: agent tokens, the Worker's agent API and `/mcp`,
Settings ▸ Agents, iPhone fixes; Opus). The plan: [plan.md](../archive/plans/m8-plan.md). Details, transcripts and curl examples:
[results-local.md](results-local.md), [results-remote.md](results-remote.md). Decisions M8-1…M8-25 are in PLAN §15i.
**Worker deployed** (version 9539dfc6, with your standing OK): features now end with `agents`.

## How to use it

**On the Mac** (the app must be running for writes; it starts itself hidden if not):
```sh
bit search --query "#travel" --agent me          # any tool: bit <tool> --arg value; --text for a readable form
bit mcp                                          # MCP over stdio, for an agent host on this Mac
```
Settings ▸ General ▸ Install Command Line Tool… links `bit.app/Contents/Helpers/bit` into your PATH. An agent host's MCP
config: `{"command": "bit", "args": ["mcp", "--agent", "claude-code"]}`.

**Anywhere else**: Settings ▸ Agents ▸ New Agent Token… (Read Only or Read and Write; shown once), then
`POST https://bit.ij5.dev/mcp` (MCP, Streamable HTTP) or `POST https://bit.ij5.dev/api/agent/<tool>` with
`Authorization: Bearer <token>`. Revoke it in the same place.

**Tools** (same names and JSON both ways): `search`, `read_page`, `list_tree`, `create_page`, `update_page` (whole body
against a `baseUpdated`, merged; `append`; `replace`), `set_property`, `query_collection`, `append_daily`, `list_tags`,
`import` (many Markdown files with attachments, Obsidian and Notion names and links resolved, Notion CSV → collection,
`dryRun`, resumable), `export` (local only). Every agent body change keeps a version "agent: <name>", so Revert To undoes it
on every device.

## What landed

| Item | Result |
|---|---|
| Tool layer (M8-2) | One Swift type over `Store`: agent ops as `agent-<name>`, a synced `agent` revision before each body change, a stale `baseUpdated` merged through the paragraph merge, an unknown one refused (`conflict`) |
| Local transport (M8-1) | Unix socket next to the store, 0600 and same-user peers, JSON-RPC; idle costs nothing; the `bit` CLI (4.6 MB, inside the app) and `bit mcp`; reads offline from the database read-only; writes start the app hidden |
| Bulk import (M8-6) | Front matter, folders, Obsidian `[[Title]]` / `[[Title\|alias]]` / `[[Title#Heading]]`, Notion `Title <hex>.md`, embeds as blobs, CSV as a collection, dry run, resume via a hidden `_source`. Pinned by shared fixtures (a mini Obsidian vault and Notion export with `expected.json`) that the Swift tests and the Worker's tests both check |
| Agent tokens (M8-3) | Minted, listed and revoked by a signed-in device; hashed; never hold back compaction; feature `agents` |
| Remote API (M8-4, M8-5) | `/api/agent/<tool>` and stateless `/mcp`; reads from the snapshot, writes as the agent's own device with a revision first; read-only tokens, 60 writes a minute, import limits; the Worker merges a stale `baseUpdated` against the op log's body at that time |
| Settings ▸ Agents | Mac pane and iPhone row, only when signed in and the server has `agents`. [Mac](remote-shots/mac-agents.png), [iPhone](remote-shots/iphone-agents.png), [token](remote-shots/iphone-agent-token.png) |
| GitHub-style diff (your feedback) | Revert To: hunks with 3 lines of context, old/new line numbers, `+`/`−`, red/green rows, changed words highlighted (Hangul too), folded gaps that open in place, `+N −M`. [Mac](screenshots/mac-diff-light.png), [iPhone](screenshots/iphone-diff-dark.png) |
| No Keychain prompts (your feedback) | The Mac app is signed with your Apple Development certificate when the team is set (ad hoc otherwise), so its identity is stable across builds; the token is read once a launch. **One last prompt after you install it: Always Allow** |
| iPhone fixes (M8-9) | Table edits and the other block edits keep the earlier undo history; heading links scroll without the keyboard; the page-link sheet finds titles with `#` |
| `tools/shot.sh` | Takes a process id, so it never captures your running bit |

## Tests

74 BitKit tests (67 before: agent tools on a scratch store, import against the fixtures, the diff, and opt-in remote tests). `Server/test/agent-api.mjs` against `wrangler dev`: **79 checks pass** (rerun by the lead after the merge),
covering every tool over both routes, read-only, revocation, the rate limit, the agent's ops reaching a device's
WebSocket, and both fixtures. `AgentRemoteTests` (opt-in, `BIT_WRANGLER`): two real sync engines, one clock 10 minutes
ahead; the agent edit lands once on each, merges with an unsent local edit, and its revision arrives.

## Benchmarks

Mac, Release, after the merge (load ~4: your apps and bit running).

| | M7 | **M8** |
|---|---|---|
| Typing p50, Latin / Korean / structural (3 runs) | 2.7–2.9 / 2.2–2.4 / 2.9–3.1 | **2.8–2.9 / 2.3–2.5 / 2.8–3.1** |
| Long note scroll: p99, dropped, height changes | 1.03 ms, 0, 0 | **1.02 ms, 0 of 1,032, 0** |
| 500-row table: open, p50 / p99, dropped | 304 ms, 2.8 / 7.6, 4 | **299 ms, 2.8 / 7.5, 4 of 357** |
| Journal, 366 days: open, scroll p99, dropped | 55 ms, 4.1 ms, 0 | **58 ms (3 runs 58–59), 4.1–4.2 ms, 0** |
| Diff of a 20k-word page | — | 13 ms (model) |

## App size

| | M7 | M8 |
|---|---|---|
| Mac app | 59 MB | **64 MB** (the `bit` CLI, 4.6 MB, links its own BitKit) |
| iPhone app (Simulator build) | 59 MB | **60 MB** |

## Risks

- **An agent token is the key to the vault** until revoked: no expiry, no per-page scope, on the open internet behind the
  token alone (like device tokens). Revoke unused ones.
- **Revision volume**: every agent body change makes a synced revision; a chatty agent fills history on every device.
  Coalescing (e.g. one per agent per page per 10 minutes) is proposed for the optimization audit.
- Remote search has no Korean spacing or 초성 matching (the local one does); a daily note a remote agent creates gets an English
  title, and "today" comes from the caller's time zone unless the agent passes `date`.
- The Worker reads the whole snapshot per call: fine for a personal vault, slower past tens of thousands of pages.
- `-BitQuitAfterSnapshot` doesn't quit while a sheet is up (test hook only).
- Process: one test command took a capture of your running bit window by mistake (deleted unopened); old `bit-export-*`
  temp folders were removed along with an agent's own.

## Decisions (PLAN §15i)

M8-1…M8-9 as planned (M8-3 changes §6 C: agent tokens instead of Access service tokens); M8-10…M8-25 from the agents:
`_source`; merge bases; a revision per agent edit; socket paths and same-user peers; hidden auto-start; SIGTERM saves;
import takes any file as a blob; diff pairing; token format and error codes; the Worker's clock rule and merge base; remote
daily notes and search; `/mcp` stateless; Settings ▸ Agents placement; iPhone block edits through UIKit; stable Mac signing.

## Next

M9, Nearby: Mac and iPhone sync peer to peer (Bonjour, AWDL) with no internet, presence ("Open on <device>"), Handoff.
