# agentfix: an agent's update_page got 409

## Cause

`87dc315` (M8-b, 2026-11-30 12:45, "each agent write gets a millisecond of its own; a baseUpdated it can't
merge from is a conflict") made `update_page` refuse a `baseUpdated` whose millisecond holds two or more body
versions of the page, because `updated` (ISO, milliseconds) can't say which one the agent read.

That case isn't rare. A store whose HLC is ahead of its own wall clock (it ran ahead once, or it took ops
from a device that did) stamps everything at that frozen wall with a growing counter until real time
catches up. In the test the Mac's create and its edit are `…669337-0002` and `…669337-0003`. The agent reads
`updated` = that millisecond and writes right away, with no edit in between: 409.

## When it broke

Bisected on the Worker, with BitKit held at `perf` (BitKit isn't involved: m8's own BitKit fails the same way
against the m8 Worker):

| Worker at | AgentRemoteTests |
|---|---|
| `5037312` (87dc315's parent) | passes |
| `87dc315` | 409 at line 94 |
| `m8` head, `perf` | 409 at line 94 |

The test (`4fe5f88`) was written before `87dc315`. M8's "passes at 8408a37" wasn't rerun after it.

## Does production have it

Yes. The deployed Worker (fbb436d1, built from `m9` at 8800fbc) contains `87dc315`, and that rule is unchanged up to `perf`.

What a real agent sees: `409 conflict`, "The page changed since … and the server can't merge from that
version; read it again." This happens on **every** `update_page` with `baseUpdated` on a page that has two
body versions in the millisecond of its current `updated`, not only in a race. Reading again returns the same
`updated`, so retrying fails the same way. That lasts until the page gets a body version in a later
millisecond: an edit after the clock catches up, or any agent write without `baseUpdated` (`append`,
`replace`, a plain `body`), which gets its own millisecond. Only vaults whose clock ever ran ahead hit it.

**Nothing is lost.** The write is refused whole: no op, no revision. The page and the devices are untouched.
The agent's text stays only on the agent's side.

## The fix (Worker only, `abd1e4a`)

The Vault now remembers, for each agent token and page, the exact body clock it last handed that agent. That
happens on `read_page`, `create_page`, `update_page` and `append_daily`. The local layer already does the
same with `AgentTools.bases`, keyed by `id@updated`. When `baseUpdated` falls in that clock's millisecond:

- if it is still the page's body clock, the write applies;
- otherwise the write merges per paragraph from exactly that version (the op log keeps it until compaction).

Without a remembered version, nothing changes: no merge base, or two versions in the millisecond, is still a
`conflict`. That covers the case where a different token did the read. The table is `agent_bases`, one row
per (agent, page). A token's rows go when the token is revoked. The `updated` format, the tool contract and BitKit are unchanged.

Proposed decision (amends M8b-4): "`baseUpdated` merges from the version this token was handed in that
millisecond. Two versions in one millisecond that this token wasn't handed are a `conflict`." Known limit:
one token shared by two agents running at once, each reading a different version in the same frozen
millisecond. The later read wins, so the earlier reader's write merges from the later version. The local
layer has the same latest-read-wins rule.

New checks in `Server/test/agent-api.mjs` (both fail on `perf`):

- two versions in one millisecond, read and written by one token: applies;
- a device version that lands in the read's millisecond after the read: merged from the version read, both edits kept.

## What was run

- `npx tsc --noEmit`: clean.
- Against `wrangler dev`, on a fresh vault: `node test/sync-fold.mjs` (18 checks) and then `node test/agent-api.mjs` (81 checks), both pass.
- On that same vault, the whole BitKit suite with `BIT_WRANGLER` set: 93 tests in 21 suites, all pass, `AgentRemoteTests` included.
  `AgentRemoteTests` is the only suite `BIT_WRANGLER` enables.
- `PeerFuzzTests`, seeds 1–2,000, `BIT_FUZZ_MAX_MB=1500`: passes with peers (926 s) and with `BIT_FUZZ_NO_PEERS=1` (874 s).
- No Swift source changed, so BitMac and BitiOS weren't rebuilt.

## The other failure: `sync-fold.mjs` left a vault no device could join

The first full-suite run used a vault that `sync-fold.mjs` had already run on. There, `AgentRemoteTests` failed
before any agent call: the phone never got the Mac's page. Every new device looped on `GET /api/snapshot`,
because `Store.applySnapshot` threw `UNIQUE constraint failed: page.dailyDate`. The script leaves four live
daily pages for 2026-12-01 under made-up ids (`fold-a/b/c/h-…`). Real devices can't make that, since a daily
page's id is `PageID.daily(date)`, one per date. So it's test pollution, not a product bug. It doesn't depend
on today's date: any vault that ran the script once had this problem. Fix (`sync-fold.mjs` only): the script now deletes those
pages at the end, and checks that the delete was stored.

Worth knowing, but not changed: one bad entity makes BitKit's whole bootstrap fail and retry forever,
with nothing shown to the user.

## Slip

One m8 bisect run (BitKit built in a scratch checkout) started while `fable-render` held `build`. Every run after that waited for the lock.
