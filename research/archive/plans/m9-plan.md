# M9 plan: Nearby (P2P sync, presence, Handoff)

Branch `m9` from `m8`. PLAN D15, §4 "P2P", §21 "M9 · Nearby". The lead's working decisions, proposed as M9-n; they go into
PLAN §15j when the milestone closes. Two Opus agents build it:

- **m9-a** (model, transport, Mac): the peer protocol in BitKit with tests, the Network.framework transport, the server's
  peer key, the Mac side, Handoff on the Mac.
- **m9-b** (iPhone): Handoff on iPhone first (needs no model), then the iPhone side of peers once m9-a's model lands, and
  the end-to-end runs between the Simulator and a scratch Mac app.

## Principles

- The server stays the source of truth for devices that aren't near. Peer sync only makes nearby devices agree sooner,
  and works with no internet. Nothing a peer sends ever needs the server to "fix" it later: everything a peer applies is
  something the server would have delivered anyway, and the server's copy arriving later is a no-op.
- Invisible (§0.3): no peer list, no spinners, no "connected" badge. What you see is your edit on the other device about
  a quarter of a second later, and two quiet menu items when a peer is near.
- Only devices of the same vault ever talk; nothing is readable on the network.

## Proposed decisions

**M9-1 Discovery and transport.** Bonjour service `_bit-peer._tcp` over Network.framework with peer-to-peer (AWDL)
enabled (`includePeerToPeer`), so a Mac and an iPhone find each other on the same Wi-Fi or with none. Advertised and
browsed while the app is in the foreground (iPhone) or running (Mac); on iPhone, leaving the foreground closes peers
after the outbox flush (M2-13). One connection per device pair (the lower device id dials). Framing: the WebSocket's
JSON frames, length-prefixed.

**M9-2 Who may talk: a vault peer key.** The Vault holds one random 32-byte peer key, given to signed-in devices
(`GET /api/peer-key`, device token; behind feature `peers`) and cached in the Keychain (a scratch store: in its `meta`).
Connections use TLS 1.3 with that pre-shared key (Network.framework `sec_protocol_options_add_pre_shared_key`), so a
device that isn't signed in to the vault can neither connect nor read. The service's TXT record carries only a hash
of the vault id (to skip other vaults' devices) and the device id. Revoking a device rotates the key (the server mints a
new one; devices pick it up on their next connect). **Needs a Worker deploy** (standing OK: the lead deploys at merge).

**M9-3 What peers exchange: state, not log.** On connect, and then on every local write, each side sends the pages and
revisions changed since the other side's watermark (per peer, an HLC it acknowledged): each page's synced fields with
their clocks, as one `peerOps` frame of ordinary `SyncOp`s with the peer's device id, applied through the same
`applyRemote` path as server ops (per-field LWW, tombstones final). Bodies: a peer's body is merged like a remote body
(3-way, M2), but it **does not** move `syncedBody` (that stays "the last body the server has"), so the server's later
delivery of the same op is recognised by its opId/HLC and is a no-op, and our own pending body op still goes to the server.
Revisions made by merges travel too. Blobs (images) are fetched from the peer when the server doesn't have them yet
(`GET blob <sha>` frame), capped at 50 MB.

**M9-4 Presence signals.** While a peer is connected: the page menu (both apps) gains **Open on <Device>**, which sends
an `open` signal with the page id (and the caret's line); the Mac opens that page in its key window and comes forward;
the iPhone, when in the foreground, opens it (pushing the page), and otherwise does nothing. A quick capture (iPhone
New Page or an append to today) reaches the Mac within a second through M9-3; no extra signal. No other presence UI.

**M9-5 Handoff.** Both apps publish an `NSUserActivity` (`dev.ij5.bit.page`, the page id only, plus `journal` / `tasks`
places) for what's open, eligible for Handoff, with `needsSave` on page change; continuing opens that place. The
iPhone's state-restoration activity (M5-27) and Handoff share the type. Needs both apps signed with the same team: since M8-25
the Mac signs with the Apple Development certificate when `Config/Local.xcconfig` has the team, as the iPhone does;
without a team, Handoff is skipped quietly.

**M9-6 Tests.** Two in-memory stores exchanging peer frames: convergence with concurrent edits (fields and bodies),
the server's later delivery of a peer-applied op is a no-op (no duplicate revision, no extra outbox op), a tombstone
from a peer, watermarks resume after a reconnect, a wrong key can't connect (transport test on loopback). End to end:
the iPhone Simulator and a scratch Mac app on this Mac, with the network to `wrangler dev` cut: an edit on one shows on
the other.

**M9-7 M8 follow-ups in this batch.** m9-a: `-BitQuitAfterSnapshot` quits even while a sheet is up. Either agent, where it
touches the code anyway: nothing else.

## Out of scope

APNs (M2-13), a peer list or pairing UI, sharing with other people, syncing with devices of other vaults.
