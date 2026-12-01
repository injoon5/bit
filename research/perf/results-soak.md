# soak: sync under stress, and a first sync that can't get stuck

## Part 1: one bad entity no longer stops a sync (`2d4b738`)

Before, `applyRemote` ran a batch in one transaction, and any op that threw failed the whole batch. That covered
the snapshot (bootstrap), a live batch and a nearby device's batch. The engine then retried the same batch forever,
with nothing shown. The case agentfix found: a vault with four daily pages for 2026-12-01 under made-up ids threw
`UNIQUE constraint failed: page.dailyDate`, and no new device could join.

Now:

- **The batch applies in one savepoint.** Only when an op in it fails does it run again op by op, each op in its own
  savepoint. Per-op savepoints from the start would have cost about 15 % of a backlog (Debug `SyncPerfTests`, 5,050
  ops: 4.64 s against 4.02 s). With the batch first it measures the same as before: 4.13 / 4.04 / 1.50 s for
  backlog / snapshot / peer exchange, against 4.02 / 4.10 / 1.46 s with no savepoint at all.
- **An op that fails is kept, not dropped.** It is rolled back alone and kept as it came in `parked_op` (schema
  v11): the raw JSON, the source (server or `peer:<device>`) and the error. The rest applies, and `lastSeq` and the
  peer watermark move past it. Parked ops this version can read are tried again after every batch that applied something,
  the oldest 100 per pass. One that applies then leaves the table. Only errors that belong to the op are parked: a constraint, a
  type mismatch, too big, or not a database error. A full disk or an I/O error still fails the batch, as before.
- **Unreadable data is kept too.** Snapshot entities, server ops and peer ops are now decoded one element at a time.
  One that doesn't decode no longer fails the whole message; it is kept as raw JSON in `parked_op`. A server op
  that can't be read still counts its `seq`, so the log has no gap. A `revision` op without a body used to be
  skipped silently. Now it is parked.
- **The known case, two pages for one day:** a day belongs to one page, `PageID.daily(date)`, so two devices that
  make the same day make the same page. When a second page claims a day already taken, the day's own page keeps
  it. If neither is the day's own page, the smaller id keeps it, so every device picks the same one. The other page
  becomes an ordinary note at the end of the top level, with its text and properties. That change is a local edit,
  so the server and every device take it, the same way `rehomeOrphans` handles a page whose parent was deleted for
  good. A vault that `sync-fold.mjs` once polluted heals the first time any device bootstraps from it.
- Logging only (`-BitSyncLog`): the sync and peer logs now also print `rehomed=` and `parked=`.
- **Test:** `SyncTests.syncGetsPastABadEntity` bootstraps from a snapshot with three pages for one day, one on
  each side of the day's own page, plus an entity that can't be read. Then it sends a live revision op without a
  body, followed by a page op. It fails without the fix: the snapshot doesn't decode, and with the decoding fixed
  but the day rule off, the day's pages are only parked, not resolved. The fuzz now also checks that nothing was
  ever parked.

Proposed decision: a page that loses its day becomes a note rather than staying a daily page without a date,
which no view would show. Nothing is shown to the user, as with every other sync repair.

## Part 2: the soak

### Fuzz, seeds 1–10,000, `BIT_FUZZ_MAX_MB=1500`

| Run | Result |
|---|---|
| With peers (Part 1 code) | 9,998 pass, 2 fail (3339, 5107), 5,023 s |
| No peers (with the first fixes) | 10,000 pass, 4,672 s |
| With peers (with the first fixes) | 9,999 pass, 1 fail (3696, caused by the first 5107 fix), 4,885 s |
| With peers, at the head | 10,000 pass, 4,921 s |
| No peers, at the head | running when this was written; see the final message |

- **3339 (a typed line lost).** An older client sent a body op with no base and no lineage. The receiving device
  merged it from a guessed base, and that base held a line the older client had never seen, so the merge removed
  the line. Ours also won a conflict elsewhere in the page, so the version kept was theirs, and the line was gone on
  every device. **Fix:** when the base was guessed and the result drops lines of ours, ours is kept as a version
  as well, even if it won a conflict (`a76b18b`). This is only reachable from pre-M9-c clients.
- **5107 (a value only the server had).** Today's note was deleted on one device and made again. Device A had set
  a property before the delete, and that value sat in an unsent outbox row. A later edit on A coalesced into that
  row and gave the old value a new clock. The server took the value, but A's page didn't have it, and the stores
  disagreed with the server for good.
  - The first fix dropped our unsent rows older than an incoming delete (`a76b18b`). That lost two typed lines in
    seed 3696: an ack of such a row is also what remembers its body as a merge base for later merges, and without
    it a later merge read other devices' lines as deleted.
  - **The fix at the head** (`5648e4c`): the rows stay, as before, and an edit never coalesces into a row older
    than the page's last delete. It costs one primary-key lookup per coalesce. `SyncPerfTests` is unchanged:
    4.02–4.09 / 3.95–4.14 / 1.47–1.48 s.
- All three seeds are in the default set now (`1...40 + [3339, 5107, 3696]`). 3339 and 5107 failed before their
  fixes; 3696 failed with the first 5107 fix. All three pass at the head.

### The 30-minute soak (`research/perf/soak/soak.py`, seed 2026)

Two scratch Mac instances (Release, `-BitDatabase -BitServer http://127.0.0.1:8787 -BitDevSignIn YES -BitBackground
YES -BitSyncLog YES -BitSoak YES`) on one `wrangler dev` vault, with Nearby on. The driver sent edits about once a
second through each instance's agent socket and through the remote agent API. The `-BitSoak` methods cover what
agents can't do: move, trash, restore, delete for good, and Nearby off and on.

- **What ran:** 149 creates, 421 appends, 477 paragraph replaces (60 % of them hit the same paragraph on both
  devices within a second), 142 whole-body writes with `baseUpdated`, 103 property and row-property sets, 125
  collection rows, 142 local `append_daily` and 53 remote ones over three days, 96 remote appends, 101 moves, 74
  trashes, 63 restores, 23 deletes for good. Korean in 40 % of the lines. Disruptions: 7 server cuts
  (`wrangler dev` stopped for 10–60 s and restarted on the same state) and 23 Nearby cuts (15–60 s).
- **At the end:** both stores and the server snapshot agree field by field (0 differences), with nothing left in
  either outbox and nothing parked. Both stores and the server hold the same 1,455 synced revisions.
- **Every line written (1,754):** 1,201 are in a page exactly once. 157 are only in a merge's losing version, all
  from replaces of the same paragraph on both devices, where one side wins and the other is kept (M1-8 / M3; this
  is the design). 396 were replaced or deleted for good on purpose. **None lost, none written twice.**
- **Text going back:** each store was polled every 3 s. No line ever left a page and came back. No page was
  rehomed or recovered.
- **Memory** (physical footprint, `vmmap`), every 5 min: a 100.0 → 87.4 → 88.4 → 91.8 → 91.3 → 83.0 → 90.8 MB
  settled; b 100.6 → 87.5 → 89.7 → 90.6 → 89.3 → 88.8 → 88.4 MB. Flat, no growth.
- **Idle CPU:** 0.04 s of CPU in the 60 s after settling, for each instance.
- **Reconnects:** 62 per instance, about 9 per server cut (the backoff retrying while the server was down).
- **The iPhone Simulator** wasn't added. The iOS build on disk predated the fixes, and rebuilding it would have been
  a second heavy job next to the fuzz.

### Weird behavior seen

1. **The same "before the agent's edit" version twice in Revert To.** Seen 26 times in a 4-minute run and 3 times
   in the 30-minute one. Two agents edited the same version of a page: one on each device, or one on a device and
   one through the remote API. Each kept the body before its edit under a random uid. **Fix:** that revision is
   named by its text, as a merge's loser already is: `PageID.agentRevision` on devices (`2daf868`) and the same
   UUIDv5 in the Worker (`agentRevisionId`, `b72fb14`). The Worker computes it with a synchronous SHA-1, so no
   `await` falls between reading a page and committing. A 10-minute soak afterwards: 0 duplicates, 0 differences,
   0 lost, 543 lines. Test: `SyncTests.agentsEditingOneVersionKeepItOnce`, which also pins the id the Worker computes.
2. **The two fuzz seeds above.** Neither showed up in the soak itself.
3. Nothing else: no revert, no flicker, no page that moved twice, no recovered page, no parked op.

### At the head: a 15-minute soak (seed 909)

847 lines, 236 replaces, 3 server cuts and 11 Nearby cuts. Result: 0 differences, 701 synced revisions equal
everywhere, 0 duplicate revisions, 0 lines lost, 0 written twice. 79 lines are only in a losing version, all from
replaces of one paragraph on both devices. No flicker, nothing parked. Memory 98.7 → 86.6 → 89.4 → 90.2 MB (a) and
101.1 → 85.2 → 88.2 → 87.6 MB (b). Idle CPU 0.04 s in 60 s each.

## Checks at the head

- BitKit: 95 tests in 21 suites pass (the fuzz's default seeds included). `npx tsc --noEmit` is clean. Against `wrangler dev`, `sync-fold.mjs` (18
  checks) and `agent-api.mjs` (81 checks) pass.
- BitMac and BitiOS Release build at `5648e4c` (the last Swift change).

## Left

- The Worker change needs a deploy (the lead's call).
- `parked_op` has no repair UI or report: parked ops stay until a later version can apply them. The soak and the
  fuzz parked nothing.
- Ops this version can't read (or an entity type a future peer sends) are parked too but never retried by this
  version: they wait for a later one or a repair.
