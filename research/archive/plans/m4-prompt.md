# Prompt for the M4 session

Paste everything below the line into a new session in `~/Desktop/bit`.

---

Continue bit (my notes app, iPhone + Mac). M3 is done on branch `m3`. Read these first: `PLAN.md` §15d (decisions M3-1…M3-19) and §19 (the M4 plan), `research/m3/results.md`, `tools/README.md`, and your memory files.

## Ground rules (unchanged)

- **Native only.** AppKit on the Mac, UIKit on the iPhone. No Catalyst, no SwiftUI except Settings, no web views anywhere in the app. The minimum is iOS/macOS 27. Swift 6 strict concurrency.
- **Project and git.** Use XcodeGen and don't commit the .xcodeproj. Branch `m4` from `m3`, commit in chunks, **don't push**.
- **Tests** only for parser, merge, sync, store and renderer logic: few and meaningful. A new test must fail without its fix.
- **Product principles.** Text is text: storage stays markdown, and properties travel as page fields. Sync stays invisible.
- **Work autonomously.** Ask me only for real product/design decisions or credentials, and record decisions in PLAN §15e as M4-n. When I send feedback mid-session: fix it, commit, and tell me in one short message.
- **Server and data:**
  - Deploying the Worker again needs my OK each time.
  - Never set DEV_AUTH in production.
  - My wrangler login has no Access permissions; Access changes go through the browser after I log in.
  - Use scratch stores, never my notes. My real iPhone is signed in to bit.ij5.dev with real notes, so keep test data out of that vault or clean it up.
- **Don't steal focus.** Use `-BitBackground YES` and avoid `open -n` and menu clicks unless needed. Never post HID events while I'm typing.
- **Simulator.** Use the T3 device tools on the iPhone 17 Simulator. Take over a stale agent-device session; don't create another Simulator.

## Decisions already made (don't reopen)

- **Tables:** stored as pipe text, and the pipes never show, even at the caret. Mac: `NSTableView` with ⌘↩ / ⇧⌘↩ / ⌥⌘→ / ⌥⌘← and hover + buttons. iPhone: a grid.
- **Print:** the templates are Simple, Report, Speech, Letter and Handout. Simple, Letter and Handout have a Font setting (Pretendard / New York), each font with its own tuned design underneath. Korean lines break the Typst default way (no per-word boxes).
- **Mac caret:** AppKit's own; no resized caret on empty lines.
- **M4 scope:** no read-only web view; share links stay, and shared pages include their images. Q-E = **grid** (a labeled two-column property grid under the title, hidden when a page has no properties).

## Part 1: M3 follow-ups

1. **iPhone Library.** Ask me whether the drag-reorder crash and the search-close hitch are gone on my phone. If either is still there, pull the crash reports and profile with Instruments.
2. **Recent card lift shadow.** Commit 02d7742 gives the card its own targeted preview inside the controller's view. Check that the shadow is no longer clipped; if it still is, fix it.
3. **iPhone tables: edit in place (my todo).** Edit cell values right in the grid, without the custom sheet: tap a cell, type, and Return/Tab move on, like the Mac. Tapping the **first row** (the header) opens the sheet for structure (columns, align, insert and delete). Keep every change one undoable text edit; a cell edit changes one line. Write the text storage directly, never `replace(_:withText:)` off focus (that's the em-dash bug, M3-10).
4. **Quiet-machine typing benchmark.** Run `tools/bench-typing.sh` with the Simulator and other apps closed. The budget is p50 ≤ 3 ms (M2 quiet: 2.7–2.8 / 2.3–2.5 ms).
5. **iPhone images.** Check photo-picker insert and image paste on the Simulator; drag a file in with `simctl addmedia` if paste can't be driven. Then check the download on another device (a scratch vault on `wrangler dev`).
6. **Phone profile.** The free profile expires 7 days after the M3 install (about 2026-12-06). Reinstall on my iPhone before then (it may be locked; retry when unlocked).

## Part 2: M4 (PLAN §19)

1. **Properties.**
   - A synced `props` field: JSON, with per-key LWW (each key has its own clock in `clocks`).
   - Types: text, number, date, select, multi-select, checkbox and url.
   - They export as YAML front matter.
   - They show as the Q-E grid under the title, native on both platforms.
   - Gate the field through `SyncFeatures` like `printTemplate`.
2. **Collections.**
   - A page of kind `collection` holds a schema and views (both synced fields); its children are the rows.
   - Views:
     - **Table** reuses the M3 table look and controls, with one row per child page and a click on a title opening it;
     - **List** is a stock list;
     - **Gallery** shows cards with the first image (the M3 blob thumbnails) or the first lines, in `NSCollectionView` / a compositional `UICollectionView`.
   - Toolbar sort and filter use stock menus. No formulas, no relations.
   - A ` ```bit-view collection=p:… view=… ``` ` block shows a collection inside any page, overlaid like the M3 tables.
3. **Share links.**
   - Aa ▸ Share: Off / Snapshot / Live.
   - A new `HTMLRenderer` (BitKit) uses the same parse as the editor. It has the print templates' structure in CSS and math as SVG from the embedded Typst, and includes **images**: their blobs are copied to an unguessable path under the share and removed with it.
   - Upload: `PUT /api/share/<slug>`, with a random 22-character slug.
   - `bit.ij5.dev/s/<slug>` is served publicly, with `noindex` and no Access.
   - Snapshot uploads once. Live re-uploads on save (debounced). Off deletes the share.
4. **Server.**
   - An R2 `share/` prefix.
   - The GC learns about shares.
   - `/api/health` lists `collections` and `shares`.
   - Test against `wrangler dev` first; **ask me before deploying**. Check that the Access app still covers only `/api/auth`, so `/s/*` stays public.
5. **Tests:**
   - props per-key LWW across two devices;
   - a schema change against a row edit;
   - `HTMLRenderer` on the sample pages (structure, not pixels);
   - the share lifecycle in FakeVault.

## Report back

- screenshots (Mac and iPhone, light and dark where it matters);
- Part 1 results;
- M4 before/after;
- the share page with images (a screenshot of `/s/<slug>` from a scratch vault);
- benchmarks against M2/M3 (typing, scroll, a collection with 500 rows);
- app size;
- risks;
- decisions M4-n;
- design changes and why;
- an M5 plan.
