# Perf phase 2, the critical items (fable-2)

- **Date:** 2026-12-01, 09:40–11:40.
- **Branch:** `fable-2`, on top of the iPhone half of the rendering work (`446c665`, merged into `perf` as `1a17a9f`).
- **Machines:** this Mac (macOS 27.3, Release, scratch stores, launched in the background) and the iPhone 17 Simulator
  (iOS 27.3, Release, launched through agent-device).
- **Method:** in-app benches, base and fix alternated, holding `bench`; ranges are min–max of the rounds.
  - Mac: two copies of the app, the committed state before this work (`446c665`) and this work, each run on a fresh
    copy of the same seeded store. (A fresh copy matters: the cell-edit bench writes the same values every run, so a
    second run on the same store writes nothing and waits three seconds for a refresh that never comes.)
  - iPhone, the scroll item: one binary, with and without `-BitRenderBefore YES`.

## Commits

| Commit | Item |
|---|---|
| `42c38dd` | 1. A write no longer waits for the screens; collection rows read as rows (Mac #1 and #6, iPhone #3 and #4) |
| `9eed5d9` | 1, the screen's half: the Mac pane reloads only the rows that changed |
| `b09cbcf` | 2. The gallery makes only the cards on screen (Mac #2) |
| `3b01134` | 3. iPhone scrolling no longer redraws what is already drawn (iPhone #2) |
| — | 4. The 500-row table (Mac #7): handed back as an Opus brief |

Both apps build at the head (`9eed5d9`'s Mac state was built on its own too). BitKit's 95 tests pass, two of them
new (`ObservationTests`). The convergence fuzz (`PeerFuzzTests`, seeds 1–2,000, with peers, `BIT_FUZZ_MAX_MB=1500`)
passes in 914 s; perf-c's run of the same seeds before this work took 917 s.

## Summary

| Item | Before | After |
|---|---|---|
| 1. A write waits for every screen's refetch (Mac #1, iPhone #3): a cell edit's commit, 500 / 5,000 rows | 222–226 / 669–674 ms | **1.5–2.0 / 1.5–2.3 ms** |
| The same edit until the table has drawn it (Mac) | 225–229 / 672–677 ms | **10.7–11.4 / 44 ms** |
| Collections decode whole pages per row (Mac #6, iPhone #4): reading 5,000 rows | 233–235 ms | **11.6–12.4 ms** |
| 2. The 5,000-row gallery builds every card (Mac #2): open, scroll p99, frames dropped | 11.2 s, 63 ms, 2,022 of 5,919 | **0.16 s, 2.8–2.9 ms, 0** |
| 3. Every iPhone scroll step redraws every paragraph (iPhone #2): the 20,000-word note, step p50 / p99, steps over 8.33 ms | 9.6–9.7 / 27.2 ms, 11,432–11,508 of 18,660 | **0.39–0.40 / 2.2–2.3 ms, 0** |
| The photo page (48 images): step p50 / p99, steps over | 7.0–7.3 / 18.4–19.6 ms, 508–588 of 1,476 | **0.45–0.47 / 4.0–4.2 ms, 2** |
| 4. The 500-row table's 4 dropped frames (Mac #7) | | Handed back as an Opus brief, below |

## 1. A write no longer waits for the screens

**Cause, as phase 1 traced it.** Every `observe…` was a `ValueObservation.tracking(fetch)`: GRDB works the region out
from what each fetch reads, and because that can differ from fetch to fetch it has to run every live fetch on the
writer, inside every commit. A cell edit waited for the collection's rows twice (the pane and any embed), the Tasks
list, today's agenda, the sidebar's summaries and the rest.

**The change** (`Store.observe(reading:)`, `ObservedTable`).

- Every observation now **declares the tables it reads** (`.page`, `.task`, `.link`, `.blob`, `.meta`, `.outbox`,
  `.pageSearch`), and observes those whole tables (`ValueObservation.tracking(regions:)`). With a constant region
  GRDB only notes the commit on the writer and runs the fetch afterwards on a reader.
- I did not use `trackingConstantRegion`, which records the region from the first fetch. The brief asked for it only
  where the region is provably constant, and the heaviest fetch isn't: a collection's rows look a blob up only for a
  row whose preview isn't cached, so a first fetch on a warm cache never touches `blob`. Declared tables don't depend
  on what a fetch happened to read.
- `PeerSync`'s own observation (one statement on `peer_change`) declares its table too.

**Why no update can be missed.**

1. GRDB tells an observation about every commit that changes a row or a column of its region, and a region of whole
   tables is changed by any insert, update or delete in them.
2. No fetch reads a table it doesn't declare. `ObservationTests.everyObservedFetchReadsOnlyItsTablesAndStaysCurrent`
   starts every observation the store offers (13, and the search on each of its six paths) on a store that takes
   their every path, runs each fetch with GRDB recording what it selects from, and fails on a table that isn't
   declared. The two search indexes (`page_fts`, `page_search_fts`) count as their base tables, whose triggers write
   them in the same transaction.
3. The value is read after the commit that caused it; when another commit lands during a fetch GRDB fetches again,
   so the last value delivered is the database's. The same test then makes writes of every kind and requires every
   observation to hold what a fresh read gives; `aWriteDoesNotWaitForObservers` makes five writes past a slow fetch
   and requires the last one to arrive.

**The tests fail without the fix, both ways round.**

| Mutation | Result |
|---|---|
| `start` back to `.tracking(fetch)` | `aWriteDoesNotWaitForObservers`: five writes took 1.3 s (limit 0.25 s) |
| `observeCollection` declares `[.page]` only | The region check fails (`reads ["blob", "page"]`), and so does "stays current": the collection really did miss a change |

The second row is worth a note: my first version of the test passed with `.blob` left out, because the row cache
was warm by the time the fetch was recorded. The test now forgets the caches before each recording.

**What changes for the screens.** A value used to be on its way to the main thread before the awaited write returned.
Now it arrives a few milliseconds after. Code that awaits a write and then reads what an observation feeds sees the
old value for that moment. I found one such place, the Mac's New Page (it selects the new page's row in the
sidebar): the row isn't there yet, and the sidebar selects it when its reload lands, as `reload()` already did for
any reload. The self-checks that walk these paths give the same output on both builds: `sidebartree` (every step
"rows match the model"), `hits`, `cursors`, `tabletest`, and the rendering checks.

**A hazard I read on the way, not changed.** `PageSession.observed` treats any body that is neither the last saved
one nor the editor's as a change from elsewhere. If a second save starts before the first save's echo arrives, the
echo is merged in as if it were remote, with the newer text as its base, and takes the second save's edits out again
until its own echo puts them back. It needs two saves closer together than a commit plus a delivery. That was most
likely while commits took a second; it is rarer now, and still possible while the app is in the background, where
every edit saves at once. A list of the session's own bodies in flight would close it. Proposed below.

## Collections read rows as rows

`Store.fetchRows` selected whole pages (`SELECT *` into `Page`: body, lineage, clocks, schema, views) and decoded each
with `Codable`, 50 µs a row. It now reads the eight columns a row shows with a cursor, decodes properties only when
their JSON text differs from the last time (`PropsReader`, exact: the JSON is the key), and reads a body only for a
row whose preview isn't cached for its `updatedAt` (as before). The Tasks list and the agenda read dated rows through
the same properties cache, and skip rows without properties in SQL.

| Mac, two rounds | Before | After |
|---|---|---|
| `collectionRows`, 500 / 5,000 rows | 22–23 / 233–235 ms | **1.0 / 11.6–12.4 ms** |
| Table: open to laid out, 500 / 5,000 rows | 294–325 / 528–529 ms | 274–280 / **292–305 ms** |
| List: open | 144–171 / 381–415 ms | 128–136 / **169–181 ms** |
| Table: scroll p99, frames dropped (500; 5,000) | 7.1–8.3 ms, 3–4; 5.3–5.4 ms, 1–2 | 6.6–7.7 ms, 1–4; 5.0–5.4 ms, 1 |
| A cell edit: commit, 500 / 5,000 rows (three rounds) | 222–226 / 669–674 ms | **1.5–2.0 / 1.5–2.3 ms** |
| A cell edit: until the table has drawn it | 225–229 / 672–677 ms | **10.7–11.4 / 44 ms** (with the pane change below) |

| iPhone 17 Simulator, table, two rounds | Before | After |
|---|---|---|
| Open to appeared, 500 / 5,000 rows | 194–397 / 392–394 ms | 177–195 / **195–201 ms** |
| A cell edit at 5,000 rows: `setProp` / applied / drawn | 335–424 / 321–386 / 361–426 ms (one edit 1.3 s) | **4–9 / 39–46 / 92–123 ms** |
| A cell edit at 500 rows: `setProp` / applied / drawn | 37–92 / 37–66 / 76–123 ms | **4–20 / 15–41** / 83–119 ms |
| Sweep step work at 5,000 rows: p50 / p99 | 1.95–1.97 / 3.4 ms | 2.2 / 2.9–3.1 ms |

On the iPhone the last 60–75 ms of an edit, from applied to drawn, is the collection screen reloading its whole
collection view for every snapshot and the wait for the next frame; that part is unchanged (fable-2-4).

**Nothing else moved** (Mac, two rounds, same two builds): typing p50 2.6–2.7 / 2.3 / 3.2 ms before and 2.6 / 2.2–2.3 /
3.1–3.2 after (Latin, Korean, structural); the long note's scroll p99 0.90–0.92 and 0.90 ms, no height changes; the
journal's open 52–55 and 55–61 ms, its scroll p99 3.5–4.2 and 4.0–4.3 ms, nothing dropped.

## The Mac pane reloads the rows that changed

With the commit out of the way, an edit still took 190–220 ms to reach the drawn table at 500 and at 5,000 rows.
A sample of the main thread showed why: every snapshot made the pane call `reloadData()` on its table, its list and
its gallery, and rebuilding the rows on screen is about 85 ms of `NSTableView` layout. (Before, that ran while the
writer was still busy with the other fetches, so it never showed in the round trip.)

`MacCollectionPane.apply` now compares what it shows with what it showed: the same collection page, the same view
and columns, the same rows and headers in the same places. Then only the rows whose values differ are made again
(`reloadData(forRowIndexes:columnIndexes:)`, `reloadItems(at:)`). Anything else (a row added, removed, moved,
regrouped, a fold, a new sort order after the edit) reloads as before.

## 2. The gallery makes only the cards on screen

**Cause.** The gallery is an `NSCollectionView` in a scroll view of its own, sized to the gallery's whole height so
that the page's scroll view does the scrolling. A collection view makes an item for everything its scroll view
shows, so it made all 5,000 cards.

**The change** (`placeGallerySlice`). The gallery's scroll view now covers only the part of the gallery that is on
screen and as much again above and below, scrolled to that part; it moves when the page scrolls (the page's clip
view tells it), and most scroll steps leave it alone (it keeps half a screen in hand). The page still does all the
scrolling: the inner scroll view passes wheel events on. Nothing else about the gallery changed: selection, the
context menu, images arriving and group headers go through the same collection view.

| Mac, gallery | Before | After |
|---|---|---|
| 5,000 rows: open to laid out | 11.2 s (one run; phase 1: 13.0–13.4 s) | **161–165 ms** |
| 5,000 rows: scroll p50 / p99 / max, frames dropped of 5,919 | 1.2 / 63 / 168 ms, 2,022 (phase 1: p99 39–47 ms, 468–967) | **0.34 / 2.8–2.9 ms, 0** |
| 500 rows: open | 516–526 ms | **136–137 ms** |
| 500 rows: scroll p99, frames dropped of 575 | 1.4–1.6 ms, 0 | 4.9–5.1 ms, 0 |

- **The one number that went up** is the 500-row gallery's scroll p99: cards are now made as they scroll in (a row of
  them, at most 5 ms, inside a frame) instead of all at once when the page opens.
- **Seen:** `captures/gallery-5000-window.png` (the real window, the top of the 5,000-row gallery) and
  `captures/gallery-5000-middle.png` (an in-app snapshot scrolled to row 2,490 or so: the cards are there).
- **Checks:** `embedswitch`, `blockviews` and `blockheights` (a gallery inside a page), and `hits` and `cursors` on a
  collection page and on a page with embeds, give the same output as before.

## 3. iPhone scrolling no longer redraws what is already drawn

**Cause.** `-BitShow surfaces` counts it: on every 24 pt scroll step UIKit kept the very same fragment views (9 of
9) and drew every one of them again (9 draws). Each viewport layout marks every fragment view for display, whether
or not anything about it changed, and each draw is a fresh backing store. A stock text view does the same (phase 1
measured it), so this is not something bit triggered.

**The change** (`FragmentSurfaces`, iPhone only). The fragment views are a private class, `_UITextLayoutFragmentView`.
It gets one added method, an override of `setNeedsDisplay` that drops the mark when all of this holds:

- the view was just seen configured by `BitTextView` for a fragment, and still says it shows that fragment;
- it last drew that same fragment object (a fragment whose text, attributes or layout changed is a new object), at
  the size it has now, and still has its drawing;
- nothing has happened since that changes how fragments draw without making new ones. Light and dark, the tint,
  rendering attributes (find's highlights), a layout invalidated from outside, the spelling marks showing or hiding,
  and `setNeedsDisplay` on the text view itself all let go of every kept drawing.

The editor's own redraws (an image that arrived, a step of its fade) bypass it. If the class isn't there, doesn't
answer `layoutFragment`, or UIKit marks its views some other way, nothing is dropped and the text view is stock.
`-BitRenderBefore YES` turns it off.

**Proof that nothing stale is shown.** `-BitShow pixels` scrolls six pages down and back up in 24 pt steps (the
sample page, the long note, pages with images, with tables and embeds), types a line and undoes it, switches to
dark and back, and hashes what is on screen along the way.

| Page | Samples | Different with the hook on | Display marks dropped |
|---|---|---|---|
| On writing slowly | 6 | 0 | 656 |
| A very long note (the first 7,200 pt, down and up) | 30 | 0 | 7,966 |
| Photos and files | 6 | 0 | 50 |
| Two photos | 10 | 0 | 1,685 |
| Block views (a table, two embeds) | 6 | 1 | 376 |
| Two embeds | 6 | 1 | 188 |

62 of 64 samples are the same pixels, including every sample taken while scrolling, after the typed line, and in
dark and light. The two that differ are the frame right after the undo on the two pages with embeds, and they
differ the other way round: in the "before" run (which also turns D off) the embed is still a line off in that
frame, and its hash is not the page's resting one; with the changes on it is.

Find in Page was looked at in the Simulator (`-BitShow find`): the seven matches are highlighted, and stay on
their words after a scroll.

Every iPhone rendering check passes with it on (`decode`, `decode:scroll`, `reveal`, `overlaylag`, `embedswitch`,
`blockviews`, `layoutrepair`), and the redraw table of `surfaces` reads as it did (asking the text view to draw
again draws every fragment; the fragment's own view draws one).

| iPhone 17 Simulator, step work per 24 pt scroll step | Before | After |
|---|---|---|
| The 20,000-word note: p50 / p99 / max, steps over 8.33 ms of 18,660 | 9.6–9.7 / 27.2–27.3 / 37–38 ms, 11,432–11,508 | **0.39–0.40 / 2.2–2.3 / 3.5–4.8 ms, 0** |
| Photos (48 images): p50 / p99, steps over of 1,476 | 7.0–7.3 / 18.4–19.6 ms, 508–588 | **0.45–0.47 / 4.0–4.2 ms, 2** |
| Photos, first scroll (0.3 s after opening): p50 / p99 | 7.0–7.3 / 17.7–20.2 ms | **0.46 / 3.9–4.1 ms** |
| Big embeds: p50 / p99 (36 steps) | 6.6–6.9 / 29–36 ms | **0.58–0.63 / 4.6–7.4 ms** |
| Journal (366 days): step work p50 / p99 | 0.15 / 5.7 ms | 0.15–0.16 / 5.8–5.9 ms |
| Opening the sample page: first editor's first frame, second's | 119–133, 88–96 ms | 121–165, 94–96 ms |
| Opening Photos | 292–319, 99–106 ms | 229–313, 106–110 ms |
| Journal: first layout / first frame | 129–137 / 185–214 ms | 108–140 / 173–203 ms |

The stock text view phase 1 measured swept the long note at 3.6 ms a step; bit is at 0.4 ms now. "Before" here is
the same binary with the switch on, which also turns C, D and F off; Part 1 showed those don't change these numbers.

**What phase 1 proposed instead, and why not.** Smaller surfaces per fragment (its proposal a) took the long note
from 9.7 to 7.45 ms. With the redraws gone a surface is drawn once, when its fragment comes on screen, so that is
left alone: it would save a little of the first draw and risks clipped drawing.

## 4. The 500-row table's 4 dropped frames (Mac #7): handed back as an Opus brief

Understood, and intermediate: it is four small changes in two files, each measurable with the bench that exists.
Nothing in it needs the store or TextKit.

- **Where.** `Packages/BitTextKit/Sources/BitTextKit/CollectionPane+Mac.swift` (`tableView(_:viewFor:row:)`,
  `TitleCell`) and `ValueCell+Mac.swift`.
- **Measure with** `-BitSeedCollection 500 -BitBench collection -BitCollectionKind table` (Mac): scroll p99 and
  dropped frames, base and fix alternated, three rounds. Today: p99 8.0–9.2 ms, 4 dropped; the drops are the steps
  where a screenful of new rows is made (6–7 controls a row).
- **Changes, in the order of what the trace showed.**
  1. `TitleCell.configure` makes an `NSImage(systemSymbolName:)` with a symbol configuration and an attributed
     title for every row it shows. Keep the images in a small cache by symbol and point size, and skip the whole
     configure when the row's id, title, symbol, color and font are what the cell already shows.
  2. `ValueCell.configure` sets fonts and values and asks for layout every time. Remember what it was configured
     with (the definition, the value, the font, the padding) and return early when nothing differs; `layout()`
     should place the control only when the bounds or the padding changed.
  3. `tableView(_:viewFor:row:)` looks the column's definition up with `columns.first(where:)` for every cell: a
     dictionary by key, rebuilt in `reload()`.
  4. If drops remain: ask the table for the next screenful ahead of the scroll (`prepareContent(in:)` on the
     table from the page's scroll notification), so rows are made a few per step instead of a screenful at once.
- **Check** that an edited cell still updates (a cell skipped because "nothing differs" must compare the value
  it shows, not only the row id), that a theme or font change repaints every cell, and `-BitShow tabletest`.

## Proposed decisions

- **fable-2-1.** Keep the declared-tables rule: a new observation must name its tables (`observe(reading:)` won't
  compile without them), and must be added to `ObservationTests`' list so that its fetch is checked.
- **fable-2-2.** Close the save-echo hazard in `PageSession` (above) with a list of the session's own bodies in
  flight. Small, and it protects typed text; I left it because it is the editor's save path, not this batch's.
- **fable-2-3.** `FragmentSurfaces` adds a method to a private UIKit class. It is guarded three ways and falls back
  to stock, and the pixel check is the regression test for it; run `-BitShow pixels` with and without
  `-BitRenderBefore YES` on every new iOS seed. If Apple changes the class, scrolling gets slower again, not wrong.
- **fable-2-4.** The iPhone's collection screen still reloads its whole collection view on every snapshot
  (2–5 ms, phase 1). Not worth changing now.

## Not done

- **The 500-row table's dropped frames** (item 4): handed back above.
- **Nothing here ran on a phone.** The scroll numbers are the Simulator's main-thread time per step; the ratio
  (9.7 ms to 0.4 ms) is what to expect to carry over, not the absolute values.
- **The iPhone's collection screen** still reloads whole on every snapshot (fable-2-4).
- **The save-echo hazard** in `PageSession` (fable-2-2).
