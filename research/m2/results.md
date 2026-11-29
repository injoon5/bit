# M2 results (M1 follow-ups + sync), 2026-11-29

Machine: macOS 27.3, Xcode 27.3 beta 2, Swift 6.4.4, wrangler 4.169.0. iPhone 17 Simulator (iOS 27.3); physical iPhone 17 for the follow-up checks.
Branch `m2` (from `m1`). Decisions M2-1…M2-29 are in PLAN §15c.

Raw data: [bench-mac-release.json](bench-mac-release.json). Screenshots: [screenshots/before](screenshots/before) and [screenshots/after](screenshots/after).

## How to rerun

```sh
xcodegen && Packages/TypstKit/build-xcframework.sh     # once
cd Packages/BitKit && swift test                       # 18 tests: parser, store, merge, sync engine
cd Server && npm install && printf 'DEV_AUTH=1\n' > .dev.vars && npx wrangler dev --port 8787 --ip 127.0.0.1
# Mac on a scratch store, signed in to wrangler dev without Access, with a sync trace:
bit.app/Contents/MacOS/bit -BitDatabase /tmp/mac.sqlite -BitSeed YES -BitServer http://127.0.0.1:8787 -BitDevSignIn YES -BitSyncLog YES
# iPhone Simulator: the same arguments (without -BitSeed); the trace goes to <database>.synclog
tools/macshot.sh settings|icon|quickopen|completion|trash out.png [light|dark]     # real screenshots of bit's windows only
tools/bench-typing.sh 5                                                         # typing benchmark, 5 runs
```

## Part 1: M1 follow-ups

### 1. iPhone keyboard bar (M2-7)
Your picks: **Link · Task · Bold · Indent · Hide keyboard**. *Outdent* moves a list item one level back (⇧Tab); it lives on a long press of Indent.

The black band could go, but not as a keyboard accessory. Any `inputAccessoryView` is hosted in the keyboard's own window, which draws an opaque backing and clips the page at its top edge. A clear `UIView` there still showed a white band with the text cut off above it. So the bar is now a view of the page:
- it's pinned to `keyboardLayoutGuide`, shown only while the page is being edited;
- the text runs under it, with the stock bottom scroll-edge effect (`UIScrollEdgeElementContainerInteraction`) behind the buttons;
- touches between buttons fall through to the text;
- the text view gets the bar's height as bottom inset, so the caret line never hides under it.

The `[[`/`@` suggestion strip uses the same row.

| Before | After | Suggestions |
|---|---|---|
| ![](screenshots/before/iphone-keyboard-bar.png) | ![](screenshots/after/iphone-keyboard-bar.png) | ![](screenshots/after/iphone-keyboard-suggestions.png) |

### 2. Mac popovers and panels (M2-1…M2-5)
The before shots showed real bugs, not just style: the **Aa popover and the icon picker were clipped**. Their content was wider than the popover, because `view` was a stack view whose fitting size the popover never asked for.

- **Aa:** a macOS form (trailing labels, one control column, 20 pt popover margins). Each font segment is drawn in its own font. Focus Mode is a labeled switch with a one-line explanation, set apart by separators. Counts are a footnote.
- **Icon & color:** Reminders' list-icon popover: two rows of swatches spanning the grid, a ring on the selected one, the default marked "A". The symbol grid is 28 pt circles; the selected one fills with the chosen color. It's ~35% smaller than M1's (your note).
- **Open Quickly:** Spotlight's shape on macOS 27: one `NSGlassEffectView` slab, a 22 pt query line with a magnifier, a hairline, and rows with accent-colored selection (Spotlight's, even though focus stays in the field). Per your note, it **opens centered** over the window, and the sidebar search field is only a button. The panel is clipped to the glass shape, so no square backing shows at the corners (your note).
- **`[[`/`@` completion:** menu material and metrics (24 pt single-line rows: icon, title, path in secondary text), accent highlight, sized to its rows. Placement was rewritten after your note (M2-3):
  - the anchor is the typed trigger's own TextKit 2 segment rect, not `firstRect` (which landed on the line);
  - the panel never covers the line and flips above it when there's no room below. "Room" is the visible text area minus the toolbar, clipped to the screen; if neither side fits, it takes the larger side with fewer rows;
  - it stays inside that area horizontally;
  - it follows scrolling, the text view growing inside its container, window moves and resizes; it hides while the trigger is scrolled out and closes when the window resigns key.
- **Trash:** Notes' Recently Deleted on macOS 27:
  - an inset table without alternating rows: icon, title, then "where it was · trashed when", and a "Deletes In" column;
  - an empty state;
  - a bottom bar with the 30-day note and Delete Now… / Restore, enabled only with a selection;
  - ↩ or double-click restores; there's a context menu.

| | Before | After (light) | After (dark) |
|---|---|---|---|
| Aa | [before](screenshots/before/mac-settings.png) | [after](screenshots/after/mac-settings.png) | [dark](screenshots/after/mac-settings-dark.png) |
| Icon & color | [before](screenshots/before/mac-icon.png) | [after](screenshots/after/mac-icon.png) | [dark](screenshots/after/mac-icon-dark.png) |
| Open Quickly | [before](screenshots/before/mac-quickopen.png) | [after](screenshots/after/mac-quickopen.png) | [dark](screenshots/after/mac-quickopen-dark.png) |
| Completion | [before](screenshots/before/mac-completion.png) | [after](screenshots/after/mac-completion.png) | [dark](screenshots/after/mac-completion-dark.png) |
| Trash | [before](screenshots/before/mac-trash.png) | [after](screenshots/after/mac-trash.png) | [dark](screenshots/after/mac-trash-dark.png) |

Screenshots are taken with ScreenCaptureKit filtered to bit's own windows (`tools/shot.swift`), so other apps never appear in them (M2-6). The clipped glass of Open Quickly isn't captured that way, so that one is a screen capture, taken only while bit is frontmost.

### 3. iPhone link pill and search stutter
Checked by you on the iPhone 17:
- **Link pill:** gone.
- **Search:** opening is fine, but closing (✕) still hitched. Closing clears the field, and the results list was rebuilt during the dismiss animation; it no longer is (M2-29). The new build is on the phone; it isn't profiled on the device yet.

### Your notes during M2 (all done)
| Note | Change |
|---|---|
| Keyboard bar: drop the black background | The bar is a view of the page pinned above the keyboard (M2-7) |
| Add `#` to it; icons not centered | `#` cycles H2/H3; all tools are equal circles (M2-25) |
| Suggestions: align to top; create a new page from here | Top-aligned pills; a pinned New Page / Create button (M2-26) |
| Journal: tighter; too much space between dates; dot placement | A compact custom month grid with the dot in its own space (M2-23) |
| Redesign the Aa sheet | Font tiles + width + counts, sized to content (M2-24) |
| Move pages | Drag in the Library (M2-27) |
| Recent doesn't match | Its header and card corners match the lists |
| Mac: count at default size | The sidebar count uses the row's size |
| Mac: Open Quickly centered; corners; smaller icon picker; completion placement | M2-2, M2-3, M2-4 |
| Daily notes: redesign going back and forth | A todo for later (PLAN §16) |

[iphone-journal.png](screenshots/after/iphone-journal.png) · [iphone-aa-sheet.png](screenshots/after/iphone-aa-sheet.png)

### 4. Per-keystroke work (M2-8)
I profiled each keystroke. The completion-trigger check costs ~0 ms. The caret-visibility rect (`ensureLayout` + segment enumeration) costs ~1 ms when timed alone, but it mostly *moves* layout work that display does anyway. Removing it entirely saves only ~0.1 ms for Latin typing. A cheaper "is the paragraph visible" fast path was *slower* (it forced its own layout), so it was dropped.

What helps is skipping the check **while Korean text is composing**: every jamo moves the selection, and the commit right after runs the check.

M1's "1 ms regression" was mostly machine load: the same benchmark swings by ~1 ms depending on what else runs. Measured alternating M1 and M2 builds, 4 rounds each, same conditions (p50, ms):

| | M0 | M1 | **M2** |
|---|---|---|---|
| Latin keystroke at 90% of 20k words | 2.8 | 2.6–2.9 | **2.7–2.8** |
| Korean composition step | 2.2 | 2.9–3.0 | **2.3–2.5** |

In the full suite on a busy machine (Simulator, wrangler and other apps running), both builds read ~3.9 / 3.2.

### 5. Revision restore (M2-9)
- **Mac:** File ▸ Revert To ▸ the page's versions (newest first; when and why, plus a word count).
- **iPhone:** ⋯ ▸ Revert To.

Reverting saves the open text first, then restores. The replaced text is kept as a "Before reverting" version, so a revert can itself be reverted. The restored text reaches the open editor through the normal merge path, so it's undoable there too. Verified on the Mac (real menu clicks) and in the Simulator.
[mac-revert-to.png](screenshots/after/mac-revert-to.png) · [iphone-revert-to.png](screenshots/after/iphone-revert-to.png)

## Part 2: sync

### What's built
- **Server** (`Server/src`):
  - Cloudflare Access sits in front of `/api/auth/*` only. The Worker verifies the `Cf-Access-Jwt-Assertion` itself (RS256 against the team's certs, plus audience, issuer and expiry), then mints a device token. Only its SHA-256 is stored in the Vault. The token is handed only to `bit://auth`, never to an arbitrary redirect.
  - Every other route needs `Authorization: Bearer <device token>`.
  - Devices can be listed and revoked; revoking closes that device's sockets (WebSocket tags).
  - Ops are validated: shape, a field whitelist, HLC format, no HLC more than a day in the future, ≤ 500 per push. A rejected op is acked with an error, so the client drops it instead of retrying forever.
  - Snapshot: each entity's latest fields with per-field clocks (LWW by HLC). A tombstone is final, except for a newer full create (a daily note opened again). Bootstrap = snapshot + tail.
  - Compaction: an hourly alarm deletes ops at or below the lowest acked seq of active devices (unseen > 90 days doesn't count). A `since` below the floor gets `reset`, and the client re-bootstraps.
  - `wrangler dev` with `DEV_AUTH=1` (only in `.dev.vars`) signs in without Access.
- **Client** (`BitKit`):
  - `Store+Sync`: outbox send, mark in flight, ack, and apply remote ops. Per-field LWW; the body 3-way merge with the loser kept as a revision; tombstones; daily notes and the template with an implicit base; `lastSeq` stored in the same transaction.
  - `SyncEngine`: snapshot bootstrap, WebSocket backlog, contiguous `lastSeq`, a gap reconnects, sends ~0.8 s after writes settle, in-flight rows are resent on reconnect, backoff 1–60 s, revocation detected after a drop.
  - `HTTPSyncTransport` / `SyncSocket`: the Bearer token rides in the upgrade request.
- **Apps:**
  - `SyncController`: Keychain token, `ASWebAuthenticationSession` sign-in, lifecycle.
  - Settings ▸ Sync / Devices: a SwiftUI form. Mac: bit ▸ Settings… ⌘,. iPhone: Library ⋯ ▸ Settings.
  - iPhone: the socket runs in the foreground; going to the background flushes the outbox in a background task; background app refresh does a short catch-up.
  - Mac: always on; reconnects on wake and when the network comes back.
  - **No sync UI** anywhere else (§0.3).

### Tests (`swift test`, 18 total, 6 new for sync)
In-memory vault with the Durable Object's rules (seq per new opId, dedupe, ack, broadcast, backlog, LWW snapshot):

| Test | Checks |
|---|---|
| `lastWriterWinsPerField` | Newer icon wins on both. A field only one side touched survives. An older pending value is never resent over a newer remote one |
| `sendAckResendIsIdempotent` | A lost ack: the op goes again on reconnect, the server keeps one copy, the outbox empties, `syncedBody` is set |
| `concurrentBodyEditsMergeAndKeepTheLoser` | Different paragraphs: both kept. Same paragraph: the newer wins on both, the other is a "sync" revision |
| `tombstoneBeatsALateEditButKeepsItsText` | Delete forever vs an offline edit: the id is gone on both, the edit survives as a new page on both, and a later op for the id doesn't bring it back |
| `dailyNoteCreatedOnTwoDevices` | One page, both devices' lines, no conflict (needed M2-12) |
| `newDeviceBootstrapsFromTheSnapshot` | A third device gets fields, icons and `lastSeq` from the snapshot |

### End to end: Mac + iPhone Simulator against `wrangler dev`
Two scratch stores. Edits on the Mac went through Accessibility (`tools/axedit`, which edits bit's text view only); on the Simulator, through agent-device typing.

- **Bootstrap:** the Simulator started empty and loaded all 14 pages from the snapshot (`lastSeq` 14).
- **Latency, measured from the edit to the change in the other device's store:**

  | Direction | Runs | Median | Range |
  |---|---|---|---|
  | Mac → iPhone | 6 | ~1.0 s | 0.96–1.19 s |
  | iPhone → Mac (after the last keystroke) | 5 | ~1.2 s | 1.16–1.24 s |

  This is almost all intentional delay: the editor's 0.5 s save debounce plus the engine's 0.8 s settle before sending. Push → ack round trips are 2–9 ms locally (107 ms once, during server start).
- **Offline edits on both sides:** I stopped the server and edited different paragraphs on the Mac and the Simulator. After the restart, both converged to the same text with both edits in **15.6 s**, mostly `wrangler dev` startup plus the clients' reconnect backoff. Both outboxes were empty, with 0 conflicts. Both open editors updated live: [mac](screenshots/after/sync-mac-after-offline-merge.png), [iphone](screenshots/after/sync-iphone-after-offline-merge.png).
- **Same-line conflict offline:** the newer edit (the phone's) won on both devices. The Mac's losing line was kept as a "sync" revision on the device that resolved it (the iPhone): `merged=1 conflicts=1`.
- **Revoke:** removing the Simulator from the Mac's token signed the Simulator out on its next connect (credentials gone, Settings shows Sign In…). Signing in again through the real `ASWebAuthenticationSession` sheet worked.

### Bugs found by the end-to-end run (fixed)
1. **Two run loops after a network event.** The path monitor's first "satisfied" callback restarted the engine while it was still connecting. The stale loop then cleared the new loop's connection, so nothing was sent. Fix: every start gets a generation, and a stale loop never touches state. A network change only cuts the backoff wait (`reconnectNow`).
2. **App Nap stalls the Mac's save timer.** An edit made while bit is in the background (dictation, an agent, or this test) saved only after tens of seconds. Fix: a page edited while the app is inactive saves right away, and the Mac holds a user-initiated activity while the outbox has unsent rows.
3. **Two devices appending to today's note conflicted** (found by the tests). Pure insertions at the same spot now keep both, the older first (M2-12).

### Deployed
- The Worker `bit-server` is on `bit.ij5.dev` (custom domain; workers.dev is off). Smoke test:
  - `/api/health` → 200;
  - `/api/auth/device` → 302 to the Access login at `injoon5.cloudflareaccess.com`;
  - every other route without a token → 401.
- The Access application "bit sign-in" covers only `bit.ij5.dev/api/auth`: ij5.dev OIDC only (instant auth), with your "hl owner (no puzzle sign-in)" policy. The Worker checks the Access JWT against team `injoon5` and the app's AUD tag.

### Against bit.ij5.dev: Mac (scratch store) + your iPhone 17
- **Sign-in through Access:** both devices went through ij5.dev (instant auth, your owner policy). The iPhone uploaded its notes: 19 pages, including 4 daily notes. Today's note existed on both and resolved without a conflict.
- **Round trip to production:** push → ack 77–86 ms (from Korea). A page made on the Mac was on the phone at the next check.
- **Offline merge on the real phone:**
  - the iPhone in Airplane Mode changed line Three; the Mac changed line One;
  - when the phone came back, it received the Mac's edit and merged both, with 0 conflicts and no revision;
  - its merged version reached the Mac when bit came to the front, and both copies are identical:

  ```
  One: written on the Mac, while the phone was offline.
  Two: shared line.
  Three: written on the phone, offline.
  ```
- **Two bugs found on the device (fixed and installed):**
  1. **Sign-in crashed the Mac.** `ASWebAuthenticationSession` calls back on a background XPC queue, and the closure was inferred main-actor (the app's default isolation), so Swift's isolation check trapped. The Simulator happened to call back on main. The completion is now an explicit `@Sendable` closure.
  2. **Sync stayed stopped after a quick return.** Going to the background flushes for up to 8 s, then stops the socket. If you came back within those seconds, the stop still ran, so the phone merged but didn't send until the next background/foreground cycle. Now it stops only if the app is still in the background, and coming to the foreground also cuts any reconnect backoff.
- **Cleanup:** "Sync test" is in the Trash on both devices (30 days, or Delete Now). The scratch Mac device was revoked; only your iPhone stays signed in.

### Not done yet
- **Mac Keychain on an ad-hoc signed build:** the token lives in the legacy (file) keychain. Each rebuild changes the code signature, so macOS may ask once to allow access. Sign the Mac app with your team to make that stable.
- **3-Set Korean** is still untested (not enabled).
