# M9 results, agent A (m9-a): Nearby model, transport, peer key, Mac side

Branch `m9-a` from `m9` (d6747f4). Commits: `b12e97a` **BitKit: M9 model** (the iPhone agent merges up to
it), `f83fd90` Mac side, then the end-to-end follow-ups and this report.

## Tally

| Item | State |
|---|---|
| M9-3 peer protocol (BitKit) | Done. Frames, per-device watermarks, `peerOps` as ordinary `SyncOp`s through `applyRemote(.peer)`, no `syncedBody` move, no outbox ops (except a merge result, as with the server), the server's later copy a no-op, blobs (50 MB) |
| M9-1 transport | Done. `PeerSync` (Network.framework only): Bonjour `_bit-peer._tcp` / `_bit-peer-test._tcp`, peer to peer, one connection per pair (lower id dials), length-prefixed JSON, backoff, idle = listener + browser only |
| M9-2 peer key | Done. `GET /api/peer-key` (feature `peers`), rotated on revoke; cached in the Keychain (scratch: `meta`). **TLS 1.2 ECDHE-PSK, not 1.3** (see Security) |
| M9-6 model tests | Done. 6 `PeerTests`, 2 `PeerTransportTests` (loopback, wrong key), `PeerFuzzTests` (40 seeds by default); each fails without its fix (below) |
| Owner: convergence fuzz | Done, and it found **13 sync bugs**, most of them in server sync alone (M2–M8), all fixed. Tally: see Fuzz |
| M9-4 presence (Mac) | Done. Open on <Device> in the sidebar menu and the File menu (after Open in Split View); incoming `open` opens the page in the key window at the line and brings bit forward. The editor's context menu has no page commands, so no item there |
| M9-5 Handoff (Mac) | Done. `dev.ij5.bit.page` (page id, or `:journal` / `:tasks`, and the caret's line), current while the window is key, `needsSave` on change; continuing opens it at the line. Info.plist has the type. Cross-device continuation not tried (no second signed-in device here) |
| Peers on the Mac | Done. Start by `PeerPolicy`, pause on sleep, resume on wake; writes offered ~250 ms later, off the main thread |
| M9-7 | Done. `-BitQuitAfterSnapshot` ends sheets and modal sessions, then quits (exits two seconds later if anything still holds); the properties hook's early return quits too |
| End to end on the Mac | Done, both channels up, and with `wrangler dev` stopped and restarted |

## The protocol

Frames (`PeerFrame`, JSON, one per frame behind a 4-byte big-endian length; frames up to 72 MB):

| Frame | Meaning |
|---|---|
| `hello {v, device, serverDevice, name}` | First, both ways. `device` = the store's device id (the HLC node); `serverDevice` = the id Settings ▸ Devices lists (its name is what the menus show) |
| `ops {ops, upTo}` | Changes after the receiver's watermark, at most ~400 KB of ops a batch, one batch in flight |
| `ack {upTo}` | Applied; `upTo` becomes the sender's watermark for this device (persisted, `meta` `peer.wm.<device>`) |
| `blobGet {sha}` / `blob {sha, mime, data?}` | An attachment the asker lacks (≤ 50 MB); saved as "not uploaded", so this device uploads it too if the origin never does (the server keeps one copy) |
| `open {page, line?}` | Presence (M9-4) |

**Watermarks.** Not an HLC but a **local change number** (proposed M9-a1): triggers on `page` (insert,
clock change), `tombstone` and synced `revision` rows give each changed entity the next number in
`peer_change`. A device is sent what changed after its acknowledged number. An HLC watermark would miss
values that came from the server with old clocks; the number misses nothing and no write path can forget
it. Within a connection, field clocks received from the device are remembered, so nothing echoes back
(on reconnect, the device's own values are skipped the same way after its first batch).

**State, not log.** A changed page is sent as its synced fields grouped by clock (as the snapshot is
applied), so each op is exactly a state some device had. Applied with `applyRemote(ops, from: .peer(id))`:
per-field LWW, tombstones final (with the rules below), bodies merged (3-way), conflict losers kept as
revisions. Differences from the server path:

- `syncedBody` never moves (it stays the server's body).
- Each body a peer gives is remembered in `peer_body (page, clock)`. **Why the server's later delivery is a
  no-op:** when the server delivers a body op whose (page, clock) is there, it is the same body (one clock,
  one value), already merged or applied: no merge, no revision, no outbox op, no body change; only
  `syncedBody` moves forward if that clock is newer. Non-body fields: their clock is already ours, so LWW
  skips them. Tombstones: already there. Revisions: same uid. Records the server never confirms (coalesced
  away at the origin) go after 30 days.
- Our own pending ops still go to the server (M2-16's strip of an older unsent value that a peer's newer
  one beat stays: the origin of the newer value still has it in its outbox, or the server has it).
- A child whose parent hasn't arrived yet is no longer "orphaned": only a parent deleted for good
  (tombstone) moves a child to the top level. Peers break the server's causal order; the old rule moved
  children of not-yet-seen parents.

## Security model

- Only signed-in devices of the vault get the key (`GET /api/peer-key`, device token). The vault's
  32-byte key is minted on first use and **rotated when a device is revoked** (`DELETE /api/devices/<id>`
  drops it); devices refresh the key at launch, wake, network change and sign-in.
- Connections are TLS with the key as a pre-shared key; the TLS PSK is HKDF-SHA256(key, "bit peer tls v1"),
  so the raw key is only an input. A device without the key can't complete the handshake (loopback test:
  `wrongKeyCantConnect`; the TLS layer fails with "bad MAC").
- **TLS 1.2, not 1.3** (proposed M9-a2): Network.framework doesn't offer TLS 1.3 *external* PSKs (checked
  on macOS 27.3: a 1.3 PSK handshake fails with -9858 both ways; 1.2 PSK works). The suite is
  `TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256` (0xCCAC, negotiated and verified), so sessions have
  forward secrecy: a recorded session can't be read later even with the key.
- On the air: the service name is the store's device id; the TXT record has only `v`, `h` (the first 8
  bytes of SHA-256("bit-vault:" + vault id), so other vaults' devices are skipped without connecting) and
  `d` (the device id). No titles, no account.
- A scratch store advertises and browses `_bit-peer-test._tcp`, so a test build never sees a real device.

## When peers run (owner's direction: seamless, nothing to set up)

`PeerPolicy.shouldRun(signedIn:serverHasPeers:hasKey:otherDevices:active:)` (BitKit) and
`PeerController` (Apps/Shared) are the one rule both apps use:

- signed in, the server lists `peers`, the key is cached, and **the vault has another device**
  (`GET /api/devices`, cached). A one-device vault never starts Bonjour, so it never sees the local network
  permission prompt. A device signing in later is noticed on activation, wake, network change, or within
  five minutes while the vault had no other device.
- active: Mac awake (sleep stops, wake restarts); iPhone: m9-b calls `PeerController.shared.setActive(false)`
  after the background flush and `setActive(true)` on foreground.
- Local network denied, no network, any failure: the listener/browser report it in the log and stop
  quietly; the server syncs everything.
- Mac Info.plist: `NSLocalNetworkUsageDescription` "bit looks for your iPhone and other Macs on this
  network, so what you write shows up on them right away, even without internet.", `NSBonjourServices`
  (`_bit-peer._tcp`, `_bit-peer-test._tcp`), `NSUserActivityTypes`.
- No pairing, no settings, no peer list. Open on <Device> uses the device's name from Settings ▸ Devices.
- Handoff carries the caret's line (cheap: counted when the system saves the activity), and opening puts
  the caret there.

## Fuzz (the owner's requirement)

`PeerFuzzTests`: three stores (A, B near; C far), a deterministic in-memory server with the Durable
Object's rules (seq, dedupe, acks, broadcast, per-field LWW snapshot, tombstone and create rules), a
server link per device that behaves as `SyncEngine` (backlog on connect, send once caught up, in-flight
rows again after a reconnect), and the real `PeerSession` between A and B over in-memory queues. 70 random
steps a seed: body edits (end, same paragraph, middle), properties, icons, create, move, trash, restore,
delete for good, today's note on any device, a collection's schema and views, an agent's write through
the server (with a revision, its clock past the page's), either channel down or up, deliveries in random
order across channels (each channel in order, like TCP/WebSocket). Then everything online until quiet.
Seeded (`SeededRNG`, a simulated clock, seeded page ids), so a seed repeats exactly.

Asserts: (1) all stores and the server agree field by field; (2) every typed token is in a body or a
revision (unless typed before its page was deleted for good) and (2b) never twice in one line's place;
(3) the same synced revisions everywhere, no duplicate conflict text; (4) outboxes empty, and it settles
(a bound catches anything resent forever); (5) `syncedBody` = the server's body; (6) nothing deleted for
good is back (except a newer full create, M2-15).

**Result:** seeds 1–200: **peers and server together 197/200**, **server sync alone 199/200** (before the
fixes, server sync alone failed 12 of the first 20 seeds and peers made it worse). The default run is seeds 1–40 (both pass), about 9 s.

**What it found** (all fixed; marked *pre-existing* when server sync alone had it, `BIT_FUZZ_NO_PEERS=1`):

| # | Bug | Fix |
|---|---|---|
| F1 | Peers: two devices that merged to the same text with different clocks each stripped their own body op on seeing the other's: nobody sent it to the server | Only the side whose clock is older adopts the remote; the newer side keeps its op |
| F2 | *Pre-existing.* Text lost on merges with three devices: the base (`syncedBody`) was newer than what the remote's author had seen, so lines it never saw read as deleted | Body ops carry `bodyBase` (the clock of the body they started from; feature `bodyBase`); a history of bodies others had (`body_history`, 64 per page) gives the exact base; without one, the stored body with the most lines in common with the remote (fewest implied deletions on a tie, never the remote itself). A deletion needs both sides' bases (their common lines) |
| F3 | *Pre-existing.* Duplicated lines: both sides added the same line where the base lacked it | The merge result never has a line more often than the side with the most of it; two versions of one paragraph where one extends the other (same words, then more) keep the longer |
| F4 | *Pre-existing.* Ping-pong forever: devices traded reorderings of the same lines | A result that differs from a side only in order is that side; from both, the newer side's |
| F5 | *Pre-existing.* Deleting today's note for good and opening it again coalesced the new create into the unsent tombstone: deleted on the server, alive on the device | Nothing coalesces into a tombstone or a create, and a create into nothing: a create keeps the clock of when the page was made |
| F6 | *Pre-existing.* A create row absorbing later edits took their newer clock and "brought back" a page deleted after it was made | Same fix as F5 |
| F7 | *Pre-existing.* Today's note: a delete arriving after a newer re-create still deleted it (seq order), the reverse kept it | The newer of delete and create wins in either order, on the client and in the Worker (`fold`). **Worker change** |
| F8 | *Pre-existing.* Our own create of a re-made note, not acked yet, was dropped by an older tombstone the server applies before it | Kept: rebuilt from our create and later edits, the tombstone kept until our create is acked |
| F9 | *Pre-existing.* Sent-but-unacked edits of a page deleted elsewhere were purged locally while the server applied them to the page another device brought back | A remote tombstone drops only unsent rows; on resurrection our sent edits newer than the create are applied, as on the server |
| F10 | *Pre-existing.* `syncedBody` regressed when an older in-flight op was acked after a newer remote body | `syncedClock`: `syncedBody` only moves forward; it is the server's LWW body |
| F11 | *Pre-existing.* An orphan revision (arrived after its page's local delete); conflict revisions per device, not per conflict | Synced revisions stay on delete for good (hidden), as on the server; a merge loser's uid is derived from its text, so two devices that keep it keep one |
| F12 | *Pre-existing.* The M2-16 strip removed `kind`/`createdAt` from our create row: it stopped being a create | Create rows are never stripped (their clock is old, their values lose on the server anyway) |
| F13 | Peers: a stale copy of our own old body passed back by a peer merged as if new, deleting later lines | A body we had before (our own node's clock, or in our history) is a no-op from a peer |

Not fixed (documented):
- **Seed-level leftovers** (seeds 1–200): with peers 100 (below), 101 and 139 (a typed token lost in a
  merge); server alone 190 (two tokens lost). Each is a merge with a base none of the fixes could pin down
  (no `bodyBase` on that path, or a peer's state racing a server delivery). Reproduce with
  `BIT_FUZZ_SEEDS=101 swift test --filter PeerFuzzTests` (and `BIT_FUZZ_WATCH=t101x20`); next in line.
- **Two edits of one paragraph side by side.** When no base has the paragraph (the sides got it in
  different orders), two different edits of it are both kept in the text rather than one plus a conflict
  revision. Nothing is lost; the fuzz counts these, not as failures.
- **Today's note moved, deleted for good and made again on three devices at once** (seed 100 with peers):
  the Worker resets a page's fields when a create brings it back, so a move that is newer by clock but
  arrived before the delete is lost on the server while devices keep it. A proper fix changes the
  tombstone semantics (hide older fields, keep newer ones) on the Worker and the client; proposed for later.

## Tests (M9-6) and what each needs

| Test | Fails without |
|---|---|
| `PeerTests.concurrentEditsConverge` (fields and bodies, server away, then back) | F1 (3 issues); without both F3 and the shared-line interleave it never settles (duplicates grow) |
| `PeerTests.serverCopyOfPeerOpIsNoop` (peer body, same-paragraph edit, then the server's copy) | the `peer_body` record (6 issues) |
| `PeerTests.peerTombstone` (tombstone over an unsent edit, recovered page, server copy) | tombstones in peer batches (3) |
| `PeerTests.watermarksResumeAfterReconnect` | the persisted watermark (1); echo suppression (1) |
| `PeerTests.mergeLoserKeptOnce` | the text-derived revision uid (5) |
| `PeerTests.childBeforeParentStaysNested` | the tombstone-only rehome rule (2) |
| `PeerTransportTests.rightKeySyncs` / `wrongKeyCantConnect` (loopback, real TLS) | the key in the TLS parameters (3) |
| `PeerFuzzTests.convergence(seed:)` × 40 | any of F1–F13 (each was found by a failing seed) |
| `StoreTests.typingCoalescesIntoOneUnsentOp` (changed) | now expects the create as its own row (F5) |

Transcript (full suite, at this commit):

```
$ cd Packages/BitKit && swift test
Test run with 81 tests in 18 suites passed after 16.1 seconds.
$ swift test --filter PeerTests
Test concurrentEditsConverge() passed after 0.050 seconds.
Test serverCopyOfPeerOpIsNoop() passed after 0.030 seconds.
Test peerTombstone() passed after 0.029 seconds.
Test watermarksResumeAfterReconnect() passed after 0.044 seconds.
Test mergeLoserKeptOnce() passed after 0.024 seconds.
Test childBeforeParentStaysNested() passed after 0.928 seconds.
$ swift test --filter PeerTransportTests
Test rightKeySyncs() passed after 0.078 seconds.
Test wrongKeyCantConnect() passed after 0.842 seconds.
```

## End to end on the Mac (two scratch instances, one `wrangler dev` vault)

Two Release instances on two scratch stores, `-BitServer http://127.0.0.1:8787 -BitDevSignIn YES
-BitSyncLog YES -BitBackground YES`; edits through each one's agent socket (`bit --database …
append_daily`), timed until the other store has the text.

```
sync 1796019109.355 peers: started as 964c59a5 on _bit-peer-test._tcp
sync 1796019110.313 peers: dialing 964c59a5                       (B, the lower id)
sync 1796019110.324 peers: connected to Injoon’s MacBook Pro (964c59a5)
sync 1796019110.328 peer 964c59a5: sent 37 ops up to 37
sync 1796019110.343 peer 964c59a5: applied 37 ops up to 59 merged=0 conflicts=0
```

| Run | A → B (5 edits), ms after the write | B → A (3 edits) |
|---|---|---|
| Server and peers up | 268, 251, 268, 276, 278 | 265, 655*, 277 |
| `wrangler dev` stopped (peers only) | 274, 281, 280, 267, 277 | 288, 220, 266 |

(*the agent write itself took 585 ms that time.) The peer copy lands ~0.6 s before the server's (the
engine's 0.8 s send delay); ~250 ms of each figure is the push delay (writes settle first, like M2-20,
shorter). The server's later copy on B: `received 2 ops … merged=0 conflicts=0` every time, B's outbox 0,
no conflict revisions, no leftover `peer_body` rows.

Server cut, then concurrent appends to today's note on both (unsent to the server): both showed
`… - concurrent from B / - concurrent from A` in the same order. Server back (same persisted vault): both
outboxes drained (39 s: the engine's existing backoff while the server was down; it reconnects at once on
wake or a network change), today's note **byte-identical before and after** on both, 0 conflict revisions,
`syncedBody` = body, `received 8 ops … merged=0 conflicts=0`. Five `peer_body` rows remained: bodies whose
server copy never comes (the origin coalesced its offline edits), dropped after 30 days.

Presence (`-BitShow nearby` on A, B open on another page):

```
BITCHECK nearby: sidebar menu: Open in New Tab, Open in New Window, Open in Split View, Open on Injoon’s MacBook Pro, |, Pin, Icon & Color…, Copy Link, Share, Export as Markdown…, |, Move to Trash
BITCHECK nearby: sent open b6ab457a-… line 2 to Injoon’s MacBook Pro
(B) peers: open b6ab457a-… line 2
```

B switched to today's note: `screenshots/mac-open-on-device-received.png`. (Both scratch instances carry
this Mac's name; real devices have their own.) The File menu twin was empty in that run because a
background instance has no key window; it now falls back to the first window.

Handoff (`-BitShow handoff`): `BITCHECK handoff: dev.ij5.bit.page Monday, November 30 [page: b6ab457a-…, line: 4]`.

M9-7: `-BitPage Piranesi -BitShow addproperty -BitSnapshot … -BitQuitAfterSnapshot YES` exits 0 after 4 s
with both PNGs; the same run with the old plain `NSApp.terminate` hung with the sheet up and ignored
SIGTERM (bit turns it into the same blocked quit) until killed.

## Performance

Mac typing (tools/bench-typing.sh 3, while m9-b ran Simulator benches): Latin p50 2.8 / 3.0 / 2.9 ms,
Korean 2.3 / 2.4 / 2.4, structural 3.0 / 3.0 / 2.9: unchanged. Peers add one indexed insert per page write
(in the store's transaction, off the main thread); sends are throttled to 250 ms in the `PeerSync` actor.
Nothing runs while idle but the listener and the browser. Scroll, collections and journal paths are
untouched (no view code changed outside menus and Handoff).

## Proposed decisions (beyond the plan)

| # | Decision | Why |
|---|---|---|
| M9-a1 | Watermarks are a local change number per entity (`peer_change`, triggers), not an HLC | Values from the server carry old clocks; a number misses nothing, triggers can't be forgotten |
| M9-a2 | TLS 1.2 ECDHE-PSK (ChaCha20-Poly1305), PSK = HKDF of the vault key | Network.framework has no TLS 1.3 external PSK; ECDHE keeps forward secrecy |
| M9-a3 | Peers run only with another device in the vault (and signed in, `peers`, key, active) | The owner's "no surprise permission prompt" |
| M9-a4 | Body ops carry `bodyBase`; a 64-per-page history of bodies others had chooses the merge base; a deletion needs both sides' bases | F2: the single `syncedBody` base lost text with three devices (and with peers) |
| M9-a5 | Merge results: no line more often than the side with most of it; an extended paragraph replaces its shorter twin; reorder-only results take the newer side | F3, F4 |
| M9-a6 | A create is its own op and keeps its clock; the newer of create and delete wins in either order (client and Worker) | F5–F8 |
| M9-a7 | Synced revisions stay on delete for good (hidden), as on the server | F11: devices disagreed |
| M9-a8 | `syncedClock`: `syncedBody` only moves forward | F10 |
| M9-a9 | A merge loser's revision uid is derived from its page and text | Two devices merging the same conflict keep one revision |
| M9-a10 | Children move to the top level only when their parent was deleted for good | Peers deliver out of the server's causal order |
| M9-a11 | Attachments from a peer are stored as not uploaded (this device uploads too) | The origin may never reach the server |

## For the lead

- **Deploy the Worker** (at merge): `GET /api/peer-key` and `peers`, the `bodyBase` field and feature, the
  tombstone-older-than-create rule in `fold`, the key dropped on revoke. Until then: peers stay off (no
  `peers` feature) and `bodyBase` is held back by the client (`SyncFeatures`), so an M8 server keeps working.
- **API after the model commit** (additive): `Store.deviceId` is public; `PeerSync` logs `peers: started…`;
  `PeerController` (Apps/Shared) is new: the iPhone side calls `PeerController.shared.setActive(_:)` (false
  after the background flush, true on foreground), sets `PeerController.shared.onOpen`, builds Open on
  <Device> from `PeerController.shared.peers` / `name(of:)` / `open(page:line:on:)`, and needs
  `NSLocalNetworkUsageDescription` and `NSBonjourServices` in its Info.plist.
- The fuzz changed sync behavior for everyone (F2–F12), not just peers; the server-only mode passes 199
  of 200 seeds (it failed 12 of the first 20 before). Merges are more conservative: a deletion that only one side's base knew about is kept
  (resurrected rather than lost).
- The Local Network prompt: the two scratch instances found each other on this Mac without one appearing
  in my runs, but I can't see the screen; on a real first run with two devices the system will ask once
  (that's the plain text above).

## Risks

- `body_history` keeps up to 64 bodies per page (only bodies other devices had: acks, server ops, peer
  bodies). A long page edited often from several devices costs that much text again in the database.
- Peers send whole page states; a first meeting sends everything changed since the watermark 0 (the whole
  vault, once per device pair).
- The base heuristic (no `bodyBase`, e.g. from a peer or an old client) can still pick a wrong base; the
  merge's safeguards (F3, both-bases) make that a kept line, not a lost one.
- Handoff between the Mac and the iPhone needs both signed with the same team (M8-25); not tried here.
