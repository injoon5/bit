# M9 results (Nearby), 2026-11-30

Machine: macOS 27.3, Xcode 27.3 beta 2, iPhone 17 Simulator (iOS 27.3), the owner's iPhone 17.
Branch `m9` (from `m8`). Three Opus agents worked on it:

- `m9-a`: the peer model, transport and peer key, the Mac side, Handoff, and the convergence fuzz.
- `m9-b`: the iPhone side and the end-to-end matrix.
- `m9-c`: the fuzz leftovers, delete semantics, peer echo, plus a read-only Fable review of the merge base.

The plan is in [plan.md](../archive/plans/m9-plan.md). Each agent's details are in [results-mac.md](results-mac.md),
[results-iphone.md](results-iphone.md) and [results-sync.md](results-sync.md). Decisions M9-1…M9-7, M9-a1…a11,
M9-B1…B6 and M9-c1…c9 are in PLAN §15j.

**Worker deployed** as version fbb436d1 (standing OK). The features now end with `peers`, `bodyBase` and `bodyVV`.
`/api/auth/device` still answers 302 (Access), and every API route without a token answers 401. **The owner's iPhone
runs `8800fbc`**, the merged M9.

## What you get

- **Nearby sync.** A Mac and an iPhone of the same vault sync directly when they're near each other, over Wi-Fi or
  over peer-to-peer Wi-Fi with no network.
  - An edit shows on the other device about 0.3 s later (0.25–0.6 s measured), with or without internet.
  - When the server catches up, its copy changes nothing: no duplicates, reverts or extra versions.
- **Nothing to set up.** Peers start only when the vault has a second device, so a one-device vault never sees the
  local network prompt. The first time a second device is near, the system asks once ("bit looks for your iPhone and
  other Macs on this network…"). If you deny it, sync goes through the server as before. There's no peer list and no
  spinner.
- **Open on <Device>.**
  - On the Mac it's in the sidebar menu and the File menu; on the iPhone it's in the page menu, next to Share.
  - It opens the page on the other device at the same line.
- **Handoff.**
  - The page, Journal or Tasks you have open is offered to your other devices, with the line you're on.
  - Continuing opens it there. On the iPhone the keyboard stays down.
- **Sync is safer for everyone, not just peers.** The convergence fuzz found 13 bugs in M9-a and more in M9-c. Most
  were from M2–M8 and in plain server sync. All are fixed:
  - lost text with three devices;
  - duplicated lines;
  - two devices trading versions forever;
  - today's note coming back or vanishing after a delete for good;
  - pages moved under each other on two devices looping until memory ran out;
  - an iPhone whose edits stopped reaching the server after its first trip to the background (F-B1, on the owner's
    phone until today).

## How it works (short)

- **Discovery.** Bonjour `_bit-peer._tcp` with peer-to-peer enabled.
  - Each pair of devices has one connection.
  - The TXT record carries only a vault hash and a device id.
- **Encryption.** TLS with the vault's peer key, which signed-in devices get from `GET /api/peer-key`. Revoking a device
  rotates the key.
  - **The plan said TLS 1.3, but it is TLS 1.2 ECDHE-PSK (ChaCha20-Poly1305).** Network.framework has no 1.3 external
    PSK, so this is the closest available.
  - It still has forward secrecy: a recorded session can't be read later, even with the key.
- **What peers exchange: state, not log.** Each device sends the pages that changed since the other's acknowledged
  change number. They are applied through the same path as the server's ops, but never move `syncedBody`, so the
  server's later copy is recognised and does nothing.
- **Merge bases.** Bodies carry their lineage (a version vector by device, `bodyVV`), so a merge starts from the newest
  body both sides had (M9-c1).
  - When several bodies tie for newest, the base is their recursive merge, but only when both lineages prove this
    device holds all of them (M9-c9).
  - A delete for good is a floor on the Worker and on every device: older fields go, and newer ones wait under it
    (M9-c2).

## Tests

- **BitKit.** 89 tests (74 at M8), rerun by the lead after the merge. Highlights:
  - `PeerTests`: convergence, the server's copy is a no-op, tombstones, resuming watermarks, one kept merge loser,
    child before parent.
  - `PeerTransportTests`: real TLS on loopback; the right key syncs, a wrong key can't connect.
  - `PeerFuzzTests`: 40 seeds by default.
- **Fuzz, seeds 1–2,000:** 2,000 / 2,000 with peers and 2,000 / 2,000 with the server alone. The base before M9-c
  passed 1,944 and 1,970, and M8's sync alone failed 12 of the first 20.
  - Its steps: three or four devices, the server, a peer channel, every kind of edit, channels cut and restored,
    random delivery order, Revert To, stale agent writes, typing into the Trash, collection rows, a fresh sign-in, and
    an older build.
- **Worker.** `Server/test/sync-fold.mjs` and the earlier suites pass against `wrangler dev`; the typecheck passes.
- **End to end.** The iPhone Simulator and a scratch Mac app on one `wrangler dev` vault ran all six scenarios, and all
  passed (results-iphone.md):
  - both channels up;
  - the server cut, then restored;
  - the peer cut;
  - the same paragraph edited offline, in both orders;
  - trash, move, delete for good, a property, a view and a daily note;
  - an agent write.
- **Memory.** The fuzz harness grew about 3 MB a seed (about 6 GB for 2,000 seeds), and that took the Mac down twice
  during this milestone. It now stays flat at about 16 MB, with a footprint guard.

## Benchmarks

Mac, Release, foreground. The owner was away and the screen was kept awake. M8 (`main`, 530279e) and M9 (8800fbc) were
built from the same tree and alternated, three rounds each (two for images and collections). Foreground typing reads
higher than the background numbers in earlier reports for both builds.

| | M8 | **M9** |
|---|---|---|
| Typing p50, Latin / Korean / structural | 3.9–4.1 / 3.1–3.3 / 3.7–4.2 | **3.9–4.1 / 3.1–3.6 / 3.7–3.9** |
| Typing p50, background (`tools/bench-typing.sh 3`) | 2.8–2.9 / 2.3–2.5 / 2.8–3.1 (M8 report) | **3.0–3.1 / 2.3–2.5 / 3.1–3.4** (load ~5.5) |
| Long note: open to first frame | 117–126 ms | **121–126 ms** |
| Long note scroll: p99, dropped, height changes | 1.09–1.16 ms, 0, 0 | **1.19–1.21 ms, 0, 0** |
| Image page scroll: p99, dropped, height changes | 1.11–1.15 ms, 0, 0–1 | **1.26–1.36 ms, 0, 1–2** |
| Journal (366 days): open, scroll p99, dropped | 54–62 ms, 4.1–4.4, 0 | **55–57 ms, 4.3–4.4, 0** |
| Table, 500 rows: open, p50 / p99, dropped | 283–293 ms, 2.8 / 8.3–9.3, 3–4 | **287–291 ms, 2.8 / 8.7–9.2, 4** |
| Table, 500 rows grouped with two filters | 290 ms, 2.5 / 9.4, 4 | **290 ms, 2.5 / 8.9, 4** |
| Table, 5,000 rows | 501 ms, 2.8 / 5.6, 4 | **529 ms, 2.8 / 5.6, 4** |
| List, 500 rows | 137–139 ms, 0.6 / 2.0–2.1, 0 | **144 ms, 0.6 / 1.9–2.3, 0** |
| Gallery, 500 rows | 499–510 ms, 0.4 / 2.4, 0 | **496–512 ms, 0.4 / 2.4–2.6, 0** |
| Gallery, 5,000 rows | **10.2 s**, 0.4 / 17.7, 647 of 5,919 | **9.7 s**, 0.4 / 17.1, 609 of 5,919 |
| Calendar, 500 rows: open | 123–130 ms | **126–128 ms** |

- **No regression:** every M9 figure is within M8's run-to-run spread.
- **For the optimization pass:** the 5,000-row gallery, about 10 s to open and 10 % of frames dropped, is old and now
  on the audit's list.
- **iPhone (Simulator), from M9-b:** editor open and the journal are unchanged against the `m9` base. With a peer
  connected, an idle minute costs 0.13 s of CPU and sends nothing.
- **Apply and send:** the bookkeeping is back to M8 speed (cached statements). Typing costs about 46 µs more per edit in
  the store, for the lineage.

## App size

| | M8 | M9 |
|---|---|---|
| Mac app | 64 MB | **64 MB** |
| iPhone app (device build) | 60 MB | **60 MB** |

## Not checked here

- Handoff between two real signed-in devices.
- Peer-to-peer Wi-Fi with no Wi-Fi network at all.
- The real local-network prompt and what happens if it's denied: the Simulator doesn't enforce local-network privacy,
  and the scratch Mac instances found each other without a visible prompt.

**The owner's Mac app (`/Applications/bit.app`, from Nov 29) predates M9.** It has no peers and syncs only through the
server. Nearby sync starts once it's updated.

## Risks

- **Older builds.** Ops without lineage merge from a guessed base. The revision safety net keeps text, and the window
  closes when both apps are updated (M9-c6).
- **History limits.** `body_history` keeps 64 bodies per page. Past that, a merge starts from an older base, and two
  versions of a paragraph can sit side by side. Nothing is lost; the fuzz counts 34 / 46 such seeds in 2,000.
- **First meeting.** Peers send whole page states, so the first meeting of two devices sends everything once.
- **A late image** once stayed washed out under its placeholder until the page was reopened. It's the shared image
  fade-in, and it's on the audit's list.
- **Deleted entities on the Worker** now keep hidden newer fields, a little data that used to be dropped.

## Next

The optimization audit ([../perf/plan.md](../archive/plans/perf-plan.md)) with the owner's UI to-dos, then the repo cleanup, then
the screenshot sweep and Fable's design review.
