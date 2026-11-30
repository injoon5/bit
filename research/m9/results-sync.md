# M9-c results: sync converges with nothing lost

Branch `m9-c` from `m9` at `bbf44dc`, with `m9` (`1877c46`, m9-b merged) merged in (`abccf2d`, clean; 290481e's
per-reader `localChanges` stream checked against my `Store.swift` changes: no overlap). Head and commits: see the end.

## Tally

| Item | State |
|---|---|
| 1. Seeds 101, 139 (peers), 190 (server alone): a typed token lost | **Fixed at the root**: every body carries its lineage, the merge starts from the newest body both sides provably had, and a body made apart from ours is merged, never replaced. All three pass |
| 2. Seed 100: today's note moved, deleted for good, made again on three devices | **Fixed**: a delete for good is a *floor*, one rule on the Worker (`fold`) and every device, order-independent. New `PeerTests.deleteIsAFloorInAnyOrder` and `Server/test/sync-fold.mjs` |
| 3. Two edits of one paragraph side by side | **Mostly gone**: exact lineage gives a base with the paragraph when one newest common body exists; for the criss-cross case (several), a recursive base built only when the lineages prove this device holds all of them (so every device builds the same). Seeds ending side by side: **133 → 34** (peers), **119 → 46** (alone). Left: a device that can't prove it (history evicted, a body only a peer had), and older clients. Nothing is lost either way |
| 4. Fuzz widened, seeds 1–2000 both modes | 6 new step kinds. **m9-c 2,000/2,000 with peers and 2,000/2,000 server alone** (base: 1,944 and 1,970) |
| 5. Worker tests | `agent-api.mjs` 79/79, new `sync-fold.mjs` 17/17 against `wrangler dev`; `tsc` clean |
| Lead's additions | Echo after an edit: fixed (5 → 0 ops for 5 edits). Re-offer after a reconnect: fixed (3 + 3 → 0). Attachment from a peer first (2 s → ~0.05 s with the server down). Reconnect backoff: a nearby device's connect or lead on the server's log retries at once, backoff started over |
| Found on the way | A loop of pages moved under each other on two devices made Restore/Trash/Delete query forever (seeds 102, 114, older than M9): fixed. The fuzz harness itself leaked ~3 MB a seed: fixed, flat at ~16 MB, with a footprint guard |
| Performance | 5,000-op backlog applied: 3.07 s before, 3.13 s after. 5,000 local edits with sends: 5.41 s, 5.64 s (+46 µs an edit) |

## The failing seeds and their root causes

**101 and 139 (with peers): a base the remote never saw.** Device C merges B's body op. The op says it started
from body `653.A` (`bodyBase`), a body A only ever passed to B over the peer link, so C doesn't have it. The fallback
(`mergeBase`: the remembered body with most lines in common) picked `1192.A`, C's newest body, which is *newer than
B's op* and had A's line `agent x20 x33`. A line in the base that the remote lacks reads as "deleted by the remote":
A's line was dropped everywhere. Seed 139 is the same with C's own pending body as the guessed base.

**190 (server alone): the server kept one side, and the device that could merge never saw the other.** A types into
today's note (acked). B, offline, had made the same note; its body (newer clock, made without A's lines) wins on the
server by LWW, and A and C, having nothing pending, *replace* their body with it. Only B could have merged A's lines
back, but B had never received an op (its `lastSeq` was 0), so it bootstrapped from the snapshot, which only has
the winner. A's two lines were gone everywhere. (It doesn't need a snapshot: a device that disappears after pushing
loses the others' text the same way.)

**100 (with peers): the Worker resets a page when a create brings it back.** A move newer by clock than a delete,
arriving *before* the delete, was cleared with the delete, and the re-create started the page over; devices that got
the move after the re-create kept it.

**102, 114 (found by the new steps): pages moved under each other on two devices at once loop.** A moved under B
on one device and B under A on another: each move was fine where it was made, together they are each other's
parent and fall out of every tree. `Store.subtree` (Restore, Trash, Delete for good) is a recursive query that
then never ended, growing until the system ran out of memory (seed 114 took 10.6 GB and stopped the Mac twice;
102 the same, seen as a hang). Older than M9: any two devices could do it. Fixed both ways: the query ends on any
loop (`UNION`), and applying remote moves breaks a loop (the move that closed it, newest `parentId` clock, goes to
the top level as an edit, the same page on every device).

**1260 (with peers, found in the 2,000-seed run): an unsent edit to a page deleted elsewhere.** B restored today's
note while A had deleted it for good; B's restore reached A over the peer link (A kept it under the tombstone, as
the floor rule says), but when the tombstone reached B, B dropped its *unsent* restore op, so the server never had
it. After C made the note again, A brought B's newer values back and the server didn't. Now a device keeps sending
its outbox rows for a page deleted elsewhere: what is newer than the delete is kept out of sight everywhere (its
unsent body is still also recovered as a new page, as before).

**637 (server alone, same run): not a sync bug.** B's unsent line survived A's delete as a recovered page, and B
then deleted that page for good. The fuzz exempted only tokens *typed into* the deleted pages; it now exempts what
is in their text when they are deleted.

**117, 129 (found on the way, with the floor):** a page brought back from under a tombstone lost track of which body
the server holds (`syncedBody`): the server's body is now kept under the tombstone too.

## The fixes

### Body lineage (items 1 and 3; M9-c1)

`BodyLineage` (BitKit `Merge/BodyLineage.swift`): a body version is named by its clock; a body's **lineage**
(`bodyVV`) maps each device (the clock's node) to the newest version of that device's body it was made from.

- A local edit's lineage is the old body's (plus the old body itself); a merge's is both sides'. Stored on the
  page (`page.bodyVV`), on each remembered body (`body_history.vv`), and sent with every body op, to the server
  (feature `bodyVV`) and to peers.
- Receiving body R with our body Y: **R includes Y** (its lineage has Y's version): take it (it has our unsent
  edits too). **Y includes R**: nothing (this replaces F13's stale-copy rule and the `peer_body` bookkeeping).
  **Neither**: a paragraph 3-way merge from the **newest body both lineages include** (from `body_history`; if
  several, the lines they share; if none, what both were made from: the daily template for today's note). The
  merge result goes out as a new op, as before; of two devices that merged to the same text the newer keeps its op.
- **No device replaces a body that doesn't include its own** (seed 190's A and C now merge B's body instead of
  taking it, and send the merge). That is also what keeps lineage exact: each device's own versions form a line,
  so "includes version v of device n" is `lineage[n] >= v`. The Worker's agent writes can't promise that (the
  server takes the newest by clock), so an agent's version counts only by exact match.
- Leaving a version out of a lineage is always safe (the merge starts from an older common body, which can keep a
  deleted line, never drop a typed one), so lineage travels capped at 32 devices and `body_history` stays 64 a page.
- Ops without lineage (an older client, or a page last written before M9-c) keep the M9 path, made safer: the
  guessed base is chosen only among bodies **older than the op** (a newer one can't be what it was made from: this
  alone fixes 101/139's shape), and if such a merge drops a line ours had, ours is kept as a sync revision.
- Item 3: two different edits of one paragraph were kept side by side when the base lacked the paragraph. With
  lineage the base is a body both sides had, so when there is one newest common body it has the paragraph: one
  paragraph, the loser kept as a conflict revision. With several newest common bodies (criss-cross: both sides
  merged the same two edits), the base is their own merge from *their* common base (git's recursive merge), but
  only when the two lineages prove this device holds every one of them: for each device both lineages share, the
  newest version both include must be in one of them (`BodyLineage.frontier`/`meet`). Then the set depends only on
  the two lineages, so every device that builds the base builds the same one; otherwise the base is the lines they
  share, as before. (A plain recursive base, without that proof, removed most cases but never settled on seeds 53
  and 200: devices with different histories built different bases and traded their merges forever.) Every line of
  the recursive base was in a body both sides had, so a line it lacks is never read as deleted. This design came
  from a read-only Fable review the owner suggested. Left side by side: a device that can't prove it holds the set
  (evicted history, a body that only reached a peer: remembering bodies when offered to a peer would help, at the
  cost of a flag so the older-client guess skips them), and older clients' ops. Both versions are kept, never lost.

### A delete is a floor (item 2; M9-c2)

One rule on the Worker and every device, for any arrival order:

- A delete at clock `d` raises the entity's **floor** to `d`; every field older than the floor goes.
- The page is deleted while no create newer than its last delete survives (its `createdAt` is gone); fields newer
  than the delete are **kept out of sight** (Worker: in the deleted entity; devices: `tombstone.hidden`).
- A create newer than the delete brings the page back with what was kept; a field op older than the floor is
  ignored, whether it arrives before or after the create.
- A delete older than the page's create (today's note made again) is only a floor: older properties go.

Today's note opened again locally starts from the floor and the kept properties (as the server will have it). The
snapshot carries the floor and hidden fields; peers send a tombstone with its hidden fields, and a re-made page's
floor. A page made again under its tombstone (an M9 state) is migrated to "live with a floor".

### Peers offer nothing the other device has (lead's items; M9-c3)

- **Echo after an edit** (m9-b: the Mac sent one op back ~0.4 s after each iPhone edit): the state-based sender
  re-sent every field of the edited page the device hadn't sent *on this connection*. Now `peer_change` records
  what made an entity's last change when it was one remote op and nothing of ours (`origin`, `prevSeq`,
  `serverSeq`): a device is never offered a change it wrote itself to a state it had been sent, whichever copy
  (peer or server) arrived first.
- **Re-offer after a reconnect**: a device is never offered its own values (it has them or newer), nor a change
  that came from a server seq it has applied (its `lastSeq` travels in `hello` and in every `ack`; both optional
  fields, older builds ignore them).
- Measured in `PeerTests.nothingIsOfferedBack` (page from an earlier connection, 5 edits on A; then a server-only
  change and a reconnect): before 5 ops back and 3 + 3 re-offered, after 0 and 0.

### Attachments from a nearby device first (M9-c4)

`BlobFetch.fetch`: ask a connected device first; the server a beat (0.4 s) later, or at once when the device says it
doesn't have it; first success wins. `PeerTransportTests.blobFromThePeerFirst`: with the server taking 2 s to fail,
the peer's copy is in after ~0.05 s (before: after the server's failure, ~2 s; m9-b measured 2.3 s on devices).

### Reconnect after an outage (M9-c5)

`SyncEngine.reconnectNow()` now starts the backoff over (before it only cut the current wait, and the next failed
try was up to a minute away). `PeerController` calls `SyncController.retryNow()` when a device connects and when a
device's server `lastSeq` (hello, acks) is ahead of ours, i.e. it reaches the server. `EngineTests.nudgeStartsTheBackoffOver`:
server down for a while, a nudge whose try still fails, then the server is back: synced 1.56 s after the nudge
before (in the app: up to 60 s, nothing nudged), under 0.6 s after.

## Fuzz

New step kinds (all real paths): **Revert To** an old version; an **agent write merged on the server from a stale
`baseUpdated`** (M8-2, the server's text winning a conflict, the agent's kept as a revision); **typing into a page
in the Trash**; **collection rows** added and the same row's cell set on two devices; **a device signing in fresh**
mid-run (empty store, the snapshot, then everything); **an older build** (C's body ops without base or lineage,
toggled). Revert To deletes on purpose what that device had and the version lacks (exempt, as delete for good is).
The default run stays seeds 1–40 (both modes 17–18 s here today; the base commit's 12–15 s on the same machine,
the difference is the new steps and the fourth store).

Seeds 1–2,000, each mode, run one process at a time in 200-seed chunks (`build/fuzz/drive.sh`; the lead's memory
rules). Base = `bbf44dc` with only the harness fixes ported (its own steps); m9-c = head (with the new steps, so
the same seed number is a different run).

| | With peers | Server alone |
|---|---|---|
| Base `bbf44dc` | **1,944 / 2,000** (48 fail; 8 more stopped by the footprint watchdog: the page loop) | **1,970 / 2,000** (20 fail; 8 stopped, 2 hung) |
| m9-c, before the last two fixes | 1,999 (1260) | 1,999 (637) |
| m9-c with the shared-lines base | 2,000 / 2,000 | 2,000 / 2,000 |
| **m9-c head** (recursive base when provable) | **2,000 / 2,000** | **2,000 / 2,000** |

Item 3, seeds whose final text has one typed token in two lines (side by side): base 133 (peers) / 119 (alone);
m9-c with the shared-lines base 69 / 99; **head 34 / 46**. The duplicate check now counts one line kept once as the
title heading and once not (`# x` / `x`, which typing above it later makes identical) as side by side, not as a merge
duplicating text (seed 200 found it).

Memory: `vmmap` physical footprint 16 MB (peak 16 MB) during the runs; temp files removed per seed.

### The fuzz's own memory (lead's request)

A run grew ~3 MB a seed (13 MB → 286 MB over 100 seeds; ~6 GB for 2,000): `SimServer` held its links and each
link held the server, so every seed's world (three or four stores, their pools, the log) stayed alive. Now the
server's references are weak, the peer frame log keeps the last 64 frames, and each seed deletes its scratch
databases (they filled `$TMPDIR` by ~2.5 MB a store). After: **13 → 18 MB over 60 seeds**, `vmmap` physical
footprint 16 MB (peak 16 MB) during the long runs. Guard: after every step and settle round the harness checks
`phys_footprint` and fails the seed with its number over `BIT_FUZZ_MAX_MB` (1,500); a watchdog thread ends the
process if one call runs away between checks (`BIT_FUZZ_STOP` holds it with SIGSTOP for `sample`). That is how
seed 114's runaway query was found. The base worktree got the same harness fixes (not its model) for the baseline.

## Worker

- `fold`: the floor rule (above). Deleted entities keep hidden fields and their clocks; a live entity keeps its last
  delete as `clocks.deleted`. Older clients ignore both (they skip a deleted entity's fields and unknown clocks).
- `bodyVV` field (an object of at most 64 `node → HLC`), feature `bodyVV`; clients send it only when listed.
- Agent body writes carry `bodyBase` and the lineage of the body they changed; agent creates `bodyVV: {}`.
- **Needs a deploy** (with the M9 deploy the lead already plans: `peers`, `bodyBase`). Until then clients hold
  `bodyBase`/`bodyVV` back and merge as M9 did (with the safer guessed base); the floor rule is the server's alone
  until deployed, so seed 100's case can still differ between server and devices before it.

## Proposed decisions

| # | Decision | Why |
|---|---|---|
| M9-c1 | Bodies carry their lineage (a version vector by device); the merge base is the newest body both sides had; a body made apart from ours is merged, never replaced | Seeds 101, 139, 190: every loss was a base the other side never saw, or a replace that dropped a side |
| M9-c2 | A delete for good is a floor: older fields go, newer ones wait under the tombstone, a newer create brings them back; the same on the Worker and devices | Seed 100: order-independent, and nothing newer than a delete is lost |
| M9-c3 | Peers skip what the device has: its own values, a change it made to a state it had, server seqs it has applied | The echo and the re-offer (m9-b) |
| M9-c4 | Attachments: a connected device first, the server a beat later | 2 s → milliseconds when the server is unreachable |
| M9-c5 | A nearby device that connects or reaches the server makes the engine retry now, backoff started over | An iPhone waited up to 60 s after an outage |
| M9-c8 | A page deleted elsewhere still gets our unsent edits sent (kept out of sight by everyone), and the text is also recovered as a new page | Seed 1260: a peer may already have the edit |
| M9-c9 | Several newest common bodies: their recursive merge as the base, only when both lineages prove this device holds all of them; else the lines they share | Item 3 without breaking convergence |
| M9-c7 | Moves that loop are broken on apply (the newest move goes to the top level); tree queries end on any loop | Seeds 102, 114 |
| M9-c6 | Ops without lineage (older clients) merge from a body older than the op, and keep ours as a sync revision if a line of ours would go | Old builds during the switch can't lose text on a new device |

## Risks

- **Lineage depends on each device's versions forming a line.** The one path that could break it is an older
  client (no lineage) whose body we take after merging with a guessed base; the revision safety net covers text,
  and the window closes when both apps are updated. Agent versions count only by exact match for the same reason.
- `body_history` (64 bodies a page) bounds how far back a common body is found; past that the merge starts from
  an older one (or the template / nothing): both versions of a paragraph can then sit side by side. Nothing lost.
- Every device that sees two concurrent bodies merges (not just the one with a pending edit): a few more ops on
  the rare concurrent edit; texts converge (fuzz).
- Hidden fields under tombstones and deleted entities on the Worker keep a little data that used to be dropped.
- Typing: +46 µs per edit in the store (lineage encode, one column); the Mac typing bench (~3 ms p50) was not re-run
  here (no Mac instance, memory rules).

## Commits

On `m9-c` after `bbf44dc` (plus the merge of `m9`, `abccf2d`), oldest first:

- `8269943` BitKit: body lineage (bodyVV) for exact merge bases; a delete is a floor on every device
- `7532ba7` Worker: delete as a floor in fold, bodyVV field and feature, lineage on agent writes
- `af8303b` Worker test: a delete is a floor in any order, hidden fields, bodyVV validation and agent lineage (against wrangler dev)
- `e459c23` BitKit: the server's body is kept under a tombstone too, so a page that comes back knows it (seeds 117, 129)
- `8321f02` BitKit: peers offer nothing the other device has (no echo after an edit, no re-offer of server ops)
- `bbe5481` BitKit: a device isn't offered a change it wrote to a state it had (the echo after an edit, via the server's copy too)
- `73bf402` Sync: a nearby device that connects or reaches the server makes the engine try now, backoff started over
- `57cce31` Attachments: a connected nearby device first, the server a beat later (or at once when the device lacks it)
- `fda55a6` BitKit: apply and send stay as fast as before (cached statements for the change bookkeeping, history trimmed by key range, no history write on send)
- `ade1d30` Fuzz: Revert To, an agent write merged from a stale base, typing into a trashed page, collection rows on two devices, a device signing in fresh, an older build without lineage
- `f32049e` BitKit: pages moved under each other on two devices at once no longer loop (fuzz seeds 102, 114)
- `4b8f6fd` Fuzz harness: memory stays flat (13 to 18 MB over 60 seeds, was +3 MB a seed), a footprint guard, each seed's files removed
- `d3217bc` BitKit: a page deleted elsewhere keeps sending our unsent edits to it (seed 1260)
- `171804f` Fuzz: delete for good exempts the text in the deleted pages, not only what was typed into them (seed 637: a recovered page deleted on purpose)
- `e89df4a` this report
- the criss-cross base (item 3) and this report's update
