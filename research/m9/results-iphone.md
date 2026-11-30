# M9 results, agent B (m9-b): Nearby on iPhone, Handoff, and the end-to-end runs

Branch `m9-b` from `m9` (d6747f4), with m9-a's model (`b12e97a`), Mac side (`f83fd90`) and the `m9` head
(`bbf44dc`) merged in. Both apps build at every commit handed over.

## Tally

| Item | State |
|---|---|
| M9-5 Handoff on iPhone | Done. One `NSUserActivity` (`dev.ij5.bit.page`) per scene for the top screen: `page` (page, collection or saved search) or `place` (`:journal`, `:tasks`, the Mac's form), plus `line` in the editor; eligible for Handoff only (no search, prediction or public index); the Library resigns it. State restoration (M5-27) returns **the same object**. Continuing (warm `scene(_:continue:)` and cold `connectionOptions.userActivities`) opens the place at the line. `NSUserActivityTypes` in Info.plist. Checked on the Simulator (`-BitShow handoff`); real Handoff needs two signed devices (not checked) |
| Owner: "Handoff picks up exactly where you were" | Done. `line` = the caret's line while writing, else the first line on screen; continuing scrolls that line near the top **with the keyboard down** (`BitTextView.revealLine`). Continuing the page already on top only moves the line |
| M9-1 lifecycle (iPhone) | Done. Peers start with the foreground (`PeerController.setActive(true)`); leaving it flushes peers **and** the server in sync's existing background task (`PeerController.flush`, 3 s, alongside the server's 8 s), then stops peers unless the app came back. Nothing runs in the background beyond that |
| Owner: no surprise prompt | Done by m9-a's `PeerPolicy` (signed in, `peers` feature, key cached, another device in `GET /api/devices`). Checked: a fresh install signed in alone advertises nothing (`dns-sd -B _bit-peer-test._tcp` empty) and shows nothing. The prompt itself can't be seen on the Simulator (it doesn't enforce local-network privacy) |
| Local network keys | Done. `NSLocalNetworkUsageDescription` "bit syncs your notes directly with your Mac when they're near each other." and `NSBonjourServices` (`_bit-peer._tcp`, `_bit-peer-test._tcp`) |
| M9-4 presence (iPhone) | Done. **Open on <Device>** in the one page menu's sharing section, one item per connected device, named as in Settings ▸ Devices ("Open on Injoon's MacBook Pro"), laptop/desktop/iPhone symbol by name, with the editor's line. An incoming `open`, only while active, pushes the page on the Library's stack at the line (same path as Handoff); a page not here yet is ignored; a sheet with unsaved input keeps the screen |
| M9-6 end to end | Done, the owner's six-scenario matrix with both channels: all pass (below). Found and fixed one real sync bug on the way (older than M9) |
| Idle cost | Benches unchanged (3 alternating rounds); 60 s idle with a peer connected: 0.13 s CPU on the iPhone, 0.01 s on the Mac, no frames |

### Commits

| Commit | What |
|---|---|
| `dbac4db` | Handoff (PlaceActivity, continue, revealLine, currentLine), Open on <Device> shell, `-BitShow handoff` |
| `0153579` | BitKit: `PeerSync.flush(timeout:)` + `PeerSession.isSettled` (smallest change to m9-a's model for M9-1), loopback test |
| `70a690f`, `f292b32` | iPhone peers glue: lifecycle, flush, presence, incoming open (the first says "squashed before hand-over"; it wasn't, the merge in between made that messy: read the two together) |
| `290481e` | **BitKit: local writes reach the sync engine after a stop and start** (see Found) |
| `0cfbb9f` | Info.plist with the local network keys (the generated file was left out of `f292b32`), tools/README, logs, benches, screenshots |
| `f198119` | Handoff place keys as the Mac writes them |

## Found and fixed

**F-B1: after the first trip to the background, the iPhone stopped sending edits to the server until the next
reconnect** (M2, not M9). `Store.localChanges` was one `AsyncStream`; `SyncEngine.stop()` cancels the task
iterating it, and cancelling an `AsyncStream`'s consumer finishes the stream for good, so `start()`'s new loop
ended at once. Edits sat in the outbox (seen: the peer had the edit, the server didn't, 20 s later, `outbox 1`)
until something reconnected. Peers hid it (they observe `peer_change` themselves). Fix: each read of
`localChanges` is its own stream; a write yields to all (`LocalChanges`, Store.swift). Test
`EngineTests.writesStillSendAfterStopAndStart` fails before the fix. After it, the same run pushed 0.6 s
after typing. **This is in Store.swift (not Sync/ or Merge/), in its own commit, for the lead and m9-c to
look at**; it also means the owner's real iPhone has been holding edits until a reconnect since M2 whenever
it came back from the background without a network change.

**F-B2: Handoff of Journal and Tasks didn't match the Mac.** The Mac writes `place: ":journal"` and reads
`Place(id:)`; the iPhone wrote `"journal"`. Now `Place.id` both ways, old restoration activities still read.

**F-B3: the iPhone's committed Info.plist lacked the local network keys** (XcodeGen regenerates it from
project.yml; the regenerated file wasn't added). Without them iOS would refuse Bonjour on a real device.

## End to end (M9-6, the owner's matrix)

Setup: iPhone 17 Simulator (scratch store `m9b-e2e.sqlite`, `-BitServer http://127.0.0.1:8787 -BitDevSignIn YES
-BitSyncLog YES`) and one scratch Mac app (`-BitBackground YES`, same flags) in a fresh `wrangler dev` vault
(`--persist-to` a scratch dir). Mac edits through its agent socket (`bit --database …`), iPhone edits through
agent-device (real taps and typing). Both use `_bit-peer-test._tcp`. Checked after each step with
[e2e-iphone/compare.py](e2e-iphone/compare.py): every page's parent, kind, body, trash, pin, daily date, props,
icon, sort key and views on the iPhone, the Mac and the server's `/api/snapshot`; synced revisions; outboxes.
Logs: [e2e-iphone/](e2e-iphone/). Times are the log clocks (one machine, one clock).

| # | Scenario | Result | Latency |
|---|---|---|---|
| 0 | Fresh install, signed in, only device in the vault | No peers started, nothing advertised, no prompt. When the Mac signed in, the iPhone started peers at its next foreground and connected in ~40 ms | – |
| 1 | Both channels up: Mac → iPhone (append_daily) | Shown once; the server's copy 0.57 s later `merged=0`, no revision, no outbox op | **0.31 s** CLI write → applied on iPhone (peer leg 39 ms); server path 0.88 s |
| 1 | Both channels up: iPhone → Mac (typing) | Shown once; server copy `merged=0` | **0.62 s** last keystroke → applied on Mac (editor save ~0.5 s, peer leg 0.12 s); server path 1.1 s |
| 1 | No flicker: three bursts typed on the iPhone, the Mac's stored body polled every 30 ms | Lengths 70 → 74 → 78 → 84, never back; each server copy (0.5 s after the peer's) a no-op ([flicker-mac-body.tsv](e2e-iphone/flicker-mac-body.tsv)) | peer leg 23 ms |
| 2 | Server cut: Mac note → iPhone | Arrived through the peer | **0.68 s** from the CLI call (peer leg 0.11 s) |
| 2 | Server cut: iPhone New Page → Mac | The page appears as it's made, the text 0.46 s after typing | **0.46 s** |
| 2 | Server cut: image added on the Mac (import with a PNG) | Page in 0.44 s; the blob came from the peer when the iPhone page showed it (~2.3 s: the server is asked first and fails) | see note |
| 2 | Server cut: Open on <Device> both ways | iPhone → Mac: the Mac opened the page ([shot](screenshots/iphone-e2e-mac-opened.png)); Mac → iPhone (`-BitShow nearby`): the page pushed at line 2, keyboard down ([shot](screenshots/iphone-open-received.png)) | – |
| 2 | Server restored | Mac pushed its 2 ops and the blob at once; iPhone waited out its backoff (58 s, M2), then received 2 ops `merged=0` and pushed 2. **No duplicates (26 pages everywhere), no reverts, no extra revisions (synced 1 = 1), outboxes empty**, server equal | – |
| 3 | Peer cut by the iPhone in the background, Mac edits, server up | On return the server delivers at +0.1 s, peers connect at +1.0 s and offer the 3 ops each already had: applied `merged=0`, nothing changed, no revision | – |
| 3 | Peer cut by quitting the Mac, iPhone edits | Mac relaunch: 1 op from the server, then peers: 2 ops each way, no-ops; all equal | – |
| 4A | Same paragraph edited on both, cut off from each other and the server; reconnect **peer first**, then the server | Both merged to the same text (Mac newer wins), loser kept as **one** synced revision (same uid on both), server copies `merged=0`, outboxes drained, server equal | – |
| 4B | Same, reconnect **server first** (Mac pushed, quit; iPhone merged from the server; Mac relaunched: server, then peers) | One merge (on the iPhone), one loser revision, the same text on the iPhone, the Mac and the server (4 revisions of the page everywhere: 2 agent, 2 losers); peer frames afterwards no-ops | – |
| 5 | Trash, move, delete for good, a property, a view (sort), a property from the Mac, the same daily note (Dec 3) made on both | Each arrived through the peer, then the server's copy as a no-op; the daily note has one id on both with both lines. Final: **29 pages on iPhone, Mac and server, none differing, 1 tombstone each, 7 synced revisions each** | ~0.3–0.6 s each (agent-device taps add their own delay) |
| 6 | Remote agent write (`/api/agent/update_page`, scratch agent token) while both are near | Arrived once on each from the server (60–70 ms); the peers then offered it to each other: no-op. Line present once, one agent revision each | **~70 ms** |
| – | Idle 60 s with the peer connected | iPhone 0.13 s CPU (≈0.2 %), Mac 0.01 s, no log lines, no frames | – |

Screenshots: [alone, no prompt](screenshots/iphone-alone-no-prompt.png), [after peers start](screenshots/iphone-peers-first-start.png),
[Open on <Device> menu](screenshots/iphone-open-on-device-menu.png) and [dark](screenshots/iphone-open-on-device-menu-dark.png),
[open received](screenshots/iphone-open-received.png), [image from the peer](screenshots/iphone-s2-image-from-peer.png),
[Handoff continued at line 120](screenshots/iphone-handoff-continued.png).

### Handoff on the Simulator (`-BitShow handoff`)

```
handoff: page: scene activity dev.ij5.bit.page [line: 0, page: 01a2…] title “On writing slowly” handoff true search false top holds it true
handoff: tasks: scene activity dev.ij5.bit.page [place: ":tasks"] title “Tasks” handoff true …
handoff: library: scene activity none
handoff: continued: top long note line on top 120 keyboard false depth 2
handoff: same page: line on top 40 depth 2
handoff: place :journal: top JournalViewController     (the Mac's form)
handoff: place tasks: top TasksViewController          (an old restoration activity's form)
handoff: unknown page: depth 4                          (nothing happens)
handoff: restoration: [place: ":tasks"]                 (the same activity)
```

## Benchmarks

Release, iPhone 17 Simulator, the `m9` base build (d6747f4) and `m9-b` at `f292b32` (before F-B1 and F-B2,
neither on a benchmarked path) alternated on the same stores, holding `bench`, three rounds; raw JSON in [bench-iphone/](bench-iphone/).
A benchmark launch doesn't start sync or peers, so this shows the Handoff and presence code costs nothing on
these paths; the idle cost of a running peer is the CPU line above.

| | m9 base | m9-b |
|---|---|---|
| `editoropen`, first editor: viewDidLoad / first frame | 61–78 / 152–267 ms | 34–68 / 131–230 ms |
| `editoropen`, second editor: first frame | 70–107 ms | 95–99 ms |
| Journal (366 days): first layout / first frame | 131–147 / 189–204 ms | 121–150 / 182–217 ms |
| Journal step work p50 / p99, steps over 8.3 ms (of 6,214) | 0.17–0.19 / 5.74–6.60 ms, 1–3 | 0.16–0.17 / 5.84–6.01 ms, 1–2 |
| Journal sweep dropped (of 3,734) | 42–70 | 29–65 |

All within the run-to-run noise of either build.

## What couldn't be checked here

- **AWDL** (peer to peer with no Wi-Fi): the Simulator and the Mac share loopback. Needs the real iPhone and Mac.
- **Real Handoff**: needs two devices signed in with the same team (M8-25). The activity, its eligibility and both
  continuation paths are checked; the system picking it up isn't.
- **The local network prompt** and a denial: the Simulator doesn't enforce local-network privacy. The policy that
  holds it back (no second device, no peers) is checked; the prompt text and "denied → server only" are not.
- **Background flush on a real device**: the background task's timing is the Simulator's (generous).

## Proposed decisions (beyond the plan)

| # | Proposal | Why |
|---|---|---|
| M9-B1 | Handoff and restoration carry `line` (0-based): the caret's line while writing, else the first line on screen; continuing reveals it with the keyboard down | The owner's "exactly where you were", cheaply; the keyboard coming up on a Handoff would be a surprise |
| M9-B2 | `place` is `Place.id` (`:journal`, `:tasks`) on both apps; the iPhone also reads the colon-less form | One format; old restoration activities keep working |
| M9-B3 | A continued activity or an incoming `open` is pushed on the Library's stack; the same place on top only moves the line; a sheet holding unsaved input (`isModalInPresentation`) keeps the screen; a page not here yet is ignored | Least surprise; never lose typed input; the page usually arrives with the peer before the signal |
| M9-B4 | Open on <Device> sits first in the page menu's sharing section, one item per connected device, symbol from the device's name | It sends the page somewhere, like Share; quiet; no peer list |
| M9-B5 | The iPhone flushes peers (3 s) alongside the server (8 s) in the one background task, then stops peers unless back | M9-1 and M2-13 in one task |
| M9-B6 | An iPhone learns of a newly signed-in device at its next refresh (foreground, network change, sign-in), not live | No polling; the first Mac sign-in costs one app switch |

## Risks and things for the lead

1. **F-B1 touches `Store.swift`** (BitKit) while m9-c works on sync/merge: a small, separate commit (`290481e`);
   check it against m9-c's branch. It is a real M2 bug on the owner's phone today.
2. **Echo:** after applying an op from the iPhone, the Mac offers one op of that page back ~0.3–0.4 s later
   (`peer_change` from the apply; something, probably `bodyBase` or a field outside `known`, isn't covered by
   the echo filter). The iPhone applies it as a no-op. Harmless, but one extra frame per edit; for m9-c / the
   model owner.
3. **Server-delivered ops are re-offered to peers** after a reconnect (each side forwards what it got from the
   server since the peer's watermark): no-ops, small, by design of "state, not log". Fine; noted.
4. **Image placeholder stuck once** (S2c): the first view of a page whose image arrived late (download from the
   peer after the server failed, then the decode) drew the image at partial alpha under the skeleton until the page
   was reopened. The drawing state means `Attachments.fadeFraction` stayed < 1 or the fragment wasn't redrawn
   after the fade ended. Not peer-specific (the server path posts the same `didLoad`); I couldn't reproduce it
   without a slow download and left it for a follow-up (BitTextKit, `EditorEngine.observeAttachments`).
5. **iPhone backoff after a server outage** (M2): with the app in the foreground the next server attempt can be a
   minute away (58 s here). Peers cover a nearby Mac meanwhile; a lone iPhone just syncs a minute late.
6. **Blob from a peer** waits for the server's fetch to fail first (~2 s with the server down). Trying the peer
   first when one is connected would make images from a nearby Mac show sooner; a model change, not taken.
7. The iPhone logs `peers: connected to …` twice for one connection (cosmetic, in PeerSync's log).
