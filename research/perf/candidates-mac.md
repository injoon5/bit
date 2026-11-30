# Mac candidates (perf audit, phase 1), ranked

How to read this:
- Numbers are from [baseline-mac.md](baseline-mac.md): Release, three runs, scratch stores.
- Hot frames are from short Time Profiler traces, attached to `-BitBench` runs and symbolicated with the build's dSYM.
- Ranking: how much each one hurts how the app feels, times how often people hit it.
- Size is an estimate of the fix: easy (an hour or so), intermediate (a day, some risk), hard (a design change or a
  correctness risk).
- "Fixed in phase 1" marks the small ones perf-a fixed, with before and after numbers in
  [results-mac-phase1.md](results-mac-phase1.md).

## Top five for phase 2

1. **Every write waits for every observation's fetch on the writer** (1): 0.7–1.0 s cell edits at 5,000 rows, and a
   tax on every save, sync batch and agent call.
2. **The 5,000-row gallery realizes every card** (2): 13 s to open, a p99 of 40–47 ms while scrolling.
3. **Sort keys grow linearly** (13): 834-character keys at 5,000 siblings, slower appends, and a stack overflow in Debug.
4. **Collections decode whole pages per row** (6): 250 ms at 5,000 rows on every open and every change. It's most of
   what's left of 1 after the `datedRows` fix.
5. **An image's arrival restyles its lines** (9): intermittent height jumps on the first scroll (0–56), 12 invalidations
   per fade, and the likely cause of the washed-out late image.

## 1. Every write waits for every live observation's fetch, synchronously on the writer (critical)

- **Numbers.**
  - A cell edit (`setProp` on one row) takes **280 ms** to commit at 500 rows and **1.0 s** at 5,000. The round trip to the
    drawn table is 282–287 ms and 1,004–1,015 ms.
  - The same cost lands on **every** write while those screens are open: a typing save every 0.5 s, a tick in Tasks, an
    agent call through the socket, an applied sync batch, a peer frame.
  - **How it feels.** Editing a cell in a big collection hangs for a second. A save behind typing queues up. Sync and
    peers apply more slowly as the vault grows.
- **Hot frames** (the `celledit` trace, writer thread; 613 of 623 samples of `Store.setProp` are in the commit):
  - `Database.commit()` → `DatabaseObservationBroker.databaseDidCommit()` → `ValueConcurrentObserver.databaseDidCommit(_:)`
    → `ValueConcurrentObserver.DatabaseAccess.fetchRecordingObservedRegion(_:)`, with these fetches under it:
  - `Store.fetchRows` (observeCollection, 48 %), and `Store.datedRows` under `Store.openTasks` (observeTasks, 27 %) and
    under `Store.agenda` (observeTodaysAgenda, 25 %).
  - Below those, it's all `Page.init(from:)` → `_RowDecoder.KeyedContainer.decode`: GRDB's Codable decoding of full
    `SELECT *` page rows (body, lineage, clocks, props JSON), about **50 µs a row**.
- **Root cause.**
  - `Store.start` (`Packages/BitKit/Sources/BitKit/Store/Store.swift`) uses `ValueObservation.tracking(fetch)`, which
    assumes the observed region can vary.
  - On a `DatabasePool`, GRDB then re-runs each such observation's fetch **on the writer queue inside the commit**, to
    record its region. The writer only returns once every observer has refetched.
  - The heaviest observers decode every row of every dated collection (Tasks and the sidebar's badges, which are always
    on) and every row of each open collection (the pane).
- **Proposed fix (hard, correctness risk).**
  - Use `ValueObservation.trackingConstantRegion` where a fetch's region provably doesn't depend on the data. Then GRDB
    fetches on a reader after the commit and the writer goes free at once.
  - The risk is a fetch that reads a table only on some paths, which would stop seeing changes there. Audit each
    `observe*` (about 20) or keep `.tracking` for those.
  - Make the fetches cheap too:
    - select only the columns needed instead of `SELECT *` + Codable `Page`;
    - for `fetchRows`, skip the body when `rowCache` holds the row's preview;
    - drop the duplicate `datedRows` pass shared by `openTasks` and `agenda`.
- **Fixed in phase 1 (the easy third, about 10 lines, `b02ba93`).**
  - `Store.datedRows` now fetches each row's summary columns and `props` only, with no full `Page` decode.
  - A cell edit at 5,000 rows went from **966–972 to 692–699 ms**. At 500 rows the runs were too noisy to tell (base
    126–259, fix 228–239).
  - The rest is for Fable: the observation mode, and `fetchRows`, which is now most of what's left.

## 2. The 5,000-row gallery creates every card (critical for big collections)

- **Numbers.** Opening takes **13.0–13.4 s** (9.7 s at M9). A scroll sweep's p99 is **39–47 ms**, with 468–967 frames
  dropped of 5,919. At 500 rows it opens in 0.6 s, against 0.36 s for the table and 0.22 s for the list.
  - **How it feels.** The page beachballs for 13 s. After that, scrolling drops about one frame in eight.
- **Hot frames** (the `gallery` trace, main thread):
  - `MacCollectionPane.collectionView(_:itemForRepresentedObjectAt:)`, 769 ms: `GalleryCard.init`/`loadView`, and
    `NSTextField(labelWithString:)` ×3 a card.
  - Then Auto Layout over the whole hierarchy: `NSBitSetFindNext` in CoreAutoLayout, **19 % of all main-thread time**.
    Also `NSViewGetTransformToAncestor`, and `isFlipped` getters (878 samples) from walking 5,000 card subtrees on each
    scroll step.
- **Root cause.**
  - The gallery is an `NSCollectionView` inside `galleryScroll`, an `NSScrollView` sized to the gallery's **full** height
    (`MacCollectionPane.layout()`, `case .gallery`). That's what lets the page's own scroll view scroll it.
  - So the collection view's visible rect is all of it, and it realizes and keeps all 5,000 items.
  - The table and list are `NSTableView`s, which only make the rows in the window's visible rect, so they don't pay this.
- **Proposed fix (intermediate).** Virtualize the gallery against the page's clip view, in one of two ways:
  - Keep `galleryScroll` the height of the visible slice. Move it with the page's scroll (on the clip view's bounds
    change) and set its clip origin to match, so the collection view only realizes the cards on screen.
  - Or draw the grid in one view with reused card layers, like the calendar grid.

  Either way, check selection, drag, the context menu, image arrival, grouped headers and the `bit-view` embed (capped at
  8 rows, so unaffected).

## 3. Long page footers solve Auto Layout over and over (fixed in part)

- **Numbers.**
  - Launching on a 5,000-page vault takes **3.45–3.58 s** to the window, against 0.8–1.3 s on the sample vault. 1.4 s of
    it is today's "Due today" footer: about 200 overdue and due tasks in the seed.
  - Opening a page with 200 backlinks (30 shown) and 20 mentions takes **637–665 ms** until the footer is laid out.
  - **How it feels.** Launch and opening a well-linked page beachball for half a second to a second and a half.
- **Hot frames** (`launchvault` and `vault` traces): `EditorDocumentView.layoutContents()` →
  `PageFooterView.fittingHeight(width:)` → CoreAutoLayout `expression_merge` (32 % self), `vars_index`, `NSBitSet…`.
  `layoutContents` runs on every text-view frame change while a page opens (the estimated height settling, the idle full
  layout, `scrollRangeToVisible` in `focusEnd`), and each run re-solved the footer's stack of nested `NSStackView`s with
  wrapping labels.
- **Fixed in phase 1 (easy, 8 lines, `e8bde80`).** `PageFooterView.fittingHeight` caches the height per content and
  width, and `show(_:)` clears it.
  - Opening the hub until its footer is laid out: **626–656 → 227–254 ms**.
  - Launching on the vault: **3.34–3.40 → 2.18–2.77 s** to the window.
- **Left.**
  - One solve of a 200-row agenda is still expensive.
  - The agenda has no cap. Backlinks show 30 and mentions 20, but every due and overdue task gets a row of three or four
    stack views.
  - **Proposed (easy, a product call):** cap the agenda like the backlinks (30 and "N more in Tasks"), or lay its rows out
    by frame. Ask the owner before capping.

## 4. Open Quickly runs the store search on the main thread on every keystroke (fixed in part)

- **Numbers.** On 5,000 pages, the worst keystroke takes 45–46 ms ("lantern"), 51–53 ms ("등불"), 65–67 ms ("ㄷㅂ") and
  62–65 ms ("#travel"). `Store.search` alone takes 25–37 ms.
  - **How it feels.** Typing in Open Quickly lags a frame or several per key in a big vault, and the sidebar's search is
    the same panel.
- **Hot frames** (`vault` trace, main thread, under `QuickOpenController.search()` → `PageSearch.results`):
  - `Store.search(_:limit:db:)` 72 %. Of that, `Store.fetchSummaries` is **40 %**: every page's summary, fetched to look
    up at most 400 results.
  - The rest is FTS/LIKE `forEachStep` and snippets. Then `FuzzyMatch.score` over all 5,000 titles.
- **Fixed in phase 1 (easy, `acf765c`).**
  - `Store.search` fetches the summaries of its matches only (`WHERE id IN (…)`).
  - It makes snippets only for the results it keeps (perf-b's iPhone trace put that at 20 %).
  - `Store.search`: lantern 23 → 8 ms, 등불 35 → 15, ㄷㅂ 35 → 13, #travel 34 → 7.
  - Open Quickly's worst keystroke: 46 → 25, 51 → 31, 67 → 37, 64 → 33 ms.
  - A saved search's refresh: 31 → 15 ms. That's also less writer time at every commit while one is open; see 1.
- **Left (intermediate).**
  - Search off the main thread, latest query wins, debounced about 30 ms. Keep the title-fuzzy pass on the main thread
    for instant top hits.
  - `PageSearch` and the `[[` completion (`Completion.swift`) also fetch all summaries and build a `PageTree` on every
    keystroke. Keep one tree from `observeSummaries`.

## 5. Renaming a page rebuilds the whole sidebar (intermediate)

- **Numbers.** A title edit in the 5,000-page vault takes **82–107 ms** to reach the drawn sidebar (write → observation →
  rebuild). It happens on every save while typing in a title line.
- **Hot frames:** `SidebarViewController.reload()` → `PageTree.init` (26 %), `outlineView.reloadData()` → new
  `SidebarCell`s for every visible row (`SidebarCell.init`, 17 %), `restoreExpansion`. That's about 30 ms on the main
  thread per rebuild. The rest is the writer's commit fan-out from 1.
- **Root cause.** `observeSummaries` delivers the whole list, and the sidebar rebuilds every item and reloads the outline.
- **Proposed fix (intermediate).** Diff the new summaries against the tree. When only titles or icons changed, update
  those items and `reloadItem` them. Rebuild only on moves, adds and deletes.

## 6. Collections decode whole pages to show a row (intermediate)

- **Numbers.** `collectionRows`/`fetchRows` takes 24 ms at 500 rows and 250 ms at 5,000. It runs on every open and on
  every change to the collection, in the observation (see 1). The table opens 5,000 rows in 608–632 ms.
- **Root cause.** `SELECT *` into Codable `Page` (body, `bodyVV`, clocks, schema, views), then `rowCache` skips the body
  parse. The decode itself is the cost.
- **Proposed fix.** Select the row columns and `props`, and read the body only for rows whose `rowCache` entry is stale.
  A hand-written `FetchableRecord` for the row instead of `Codable`.

## 7. The 500-row table drops 4 frames in a fast sweep (intermediate, long-standing)

- **Numbers.** p99 8.0–9.2 ms and 4 frames dropped (the same since M4). The list and the 5,000-row table: 0–5.
- **Hot frames** (`table500` trace, the sweep):
  - `MacCollectionPane.tableView(_:viewFor:row:)` 15 %;
  - `ValueCell.layout()` 10 %;
  - `TitleCell.configure` 9 %, including `NSImage(systemSymbolName:)` for each row's icon (3 %);
  - `ValueCell.configure` 6 %.

  The drops are the steps where a new screenful of rows is made, each with 6–7 controls.
- **Proposed fix (easy to intermediate).**
  - Cache the icon images by symbol and color.
  - Make `ValueCell` lighter: skip `layout()` when the frame and value didn't change, and keep one control per type.
  - Prefetch a screen ahead with `NSTableView.prepareContent(in:)`.

## 8. Typing in the journal stalls the main thread after each save (to investigate)

- **Numbers.** Typing in a journal day: Latin p95 **3.2–25.2 ms** (2–3 ms on a page). The main thread stalls for
  **38–43 ms** after the save lands (3.5–15 ms on a page or in the vault).
  - **How it feels.** An occasional hitch while writing in the journal, the most-used place.
- **Not profiled yet.** Likely suspects:
  - `JournalViewController.rebuild()` on `observeJournal` (whole-stream compare);
  - the day cell's height re-measure (`cell(_:measured:)` → `noteHeightOfRows`);
  - the commit fan-out from 1 (`observeJournal` fetches on the writer).

  Profile with `-BitBench typingjournal` before fixing.

## 9. A decoded image restyles its lines, and the image page's first scroll can jump (intermediate)

- **Numbers.**
  - The image page's first sweep showed **0, 56 and 0** height changes in three runs (largest jump 18 pt). M9 saw 1–2, and
    the iPhone about 30.
  - The warm sweep shows 0.
- **Root cause (from code; not caught in a trace).** `EditorEngine.observeAttachments` → `refresh(source:)` →
  `restyle(lines:)` resets the attributes of the image's lines when a thumbnail is decoded, though "the drawing, not the
  size" changes.
  - Each restyle makes TextKit 2 invalidate those fragments. Until they're laid out again, their heights are estimates,
    so the document height moves.
  - The fade-in (`MarkerFade`, 12 ticks over 0.2 s) restyles on every tick. That's 12 invalidations per image.
- **Proposed fix (intermediate).** When an image arrives, redraw its fragment instead of restyling:
  - invalidate rendering only, or `setNeedsDisplay` on the fragment's rect;
  - drive the fade by the redraw;
  - restyle only if `Attachments.describe` changed the size (pixels unknown before).
- **The washed-out late image (M9).** Same path, not reproduced here. The likely ways it sticks:
  1. A tick whose `refresh(source:)` is skipped while IME composition is active (`isComposing`). The source goes into
     `arrivedSources`, but `setFade(src, 1)` has already cleared the fade, and nothing redraws until the next flush.
  2. The download's `didLoad` (posted when the blob lands, **before** any decode) starts the fade, which ends while the
     image is still undecoded. The decode's `didLoad` then fades again only if a skeleton was drawn in between.

  A redraw-driven fade that always ends with a final redraw fixes both. Fable's rendering track has the reveal and embed
  bugs; this one sits next to them.

## 10. Agent writes keep a synced revision each (from the plan, measured)

`Store.commit` keeps a revision of the old body on **every** agent body change (`reason: agent`, synced as an outbox
op). An agent appending 100 lines one call at a time makes 100 revisions with growing bodies, on every device.

- **Proposed (easy, about 10 lines).** Skip a new agent revision when the page's newest revision is the same agent's and
  under 10 minutes old. That one already holds the body from before the burst, so Revert To still undoes it all.
- **A behaviour change.** Undo by revision gets coarser within a burst. It's the plan's own proposal, but it needs the
  owner's OK.
- **Measured.** 100 `update_page --append` calls by one agent to one page leave **100 revisions holding 273 KB of
  bodies**, and 100 synced revision ops (289 KB) in the outbox. The page itself is 5.5 KB. That's quadratic in a burst's
  length, and every device stores and receives all of it.

## 11. The Worker reads the whole snapshot for every agent call (from the plan)

`VaultObject.agentCall` (`Server/src/index.ts`) does
`SELECT id, fields, clocks FROM entities WHERE entity = 'page' AND deleted = 0` and `JSON.parse`s every page's fields and
clocks before any tool runs, even `read_page` of one page. That's linear in the vault for every call.

- **Proposed (intermediate).**
  - Load lazily: an accessor that reads one page by id.
  - Iterate rows only for `search` and `list_tree`.
  - Parse `clocks` only for pages a write touches.
- **Measured** on `wrangler dev` with a 5,000-page vault: `search` takes **43–66 ms** a call, `list_tags` 55 ms and
  `append_daily` 36 ms, against 4 ms for `health`. Most of that is the per-call load and parse.

## 12. App size: 64 MB (easy to intermediate)

- **Fonts.** 27 MB, all used only by print (Typst), except the 9 MB of Nanum the editor cascades to:
  - Noto Serif KR, 8.2 MB (2 weights);
  - Pretendard, 5.5 MB (4 weights);
  - New Computer Modern, 3.9 MB (5 files);
  - DejaVu Sans Mono, 0.7 MB.

  Proposed:
  - Subset the print fonts to the glyphs Typst needs? Not possible for user text.
  - Drop a weight: Pretendard SemiBold and Medium, or Noto Serif KR Medium if the templates can use Regular/Bold.
  - Or compress (WOFF2 isn't supported by Core Text registration; Typst reads OTF/TTF).
- **The CLI.** 5.1 MB, its own BitKit and GRDB. Proposed: build BitKit (with GRDB) as one dynamic framework in
  `Contents/Frameworks` that the app and `Helpers/bit` both link. About −4.5 MB. XcodeGen change, moderate.
- **The main binary.** 33 MB; Typst's Rust static library is most of `__TEXT` (29.9 MB). Proposed:
  - build `libbit_typst` with `opt-level = "z"`, `lto = "fat"`, `codegen-units = 1`, `panic = "abort"`, and strip;
  - or load it only when exporting, as a separate dylib.

  Measure before choosing.

## 13. Sort keys grow linearly when pages are appended (intermediate, a robustness bug too)

- **Numbers.**
  - In the 5,000-row seed collection, the newest rows' `sortKey` is **834 characters**: each append at the end adds about
    one character every six.
  - `FractionalIndex.midpoint` recurses once per character and copies the arrays at each level. That's about 700k
    characters copied per append at 5,000 siblings.
  - In a Debug build it overflows the stack (SIGBUS) at about **2,700 siblings**. That's what crashed the first sync
    timing run.
  - `createPage` under one parent slows down as the list grows: 2.2 ms a page at 1,000 siblings, 4.4 ms at 2,500
    (Debug).
  - Every row carries its long key in `ORDER BY sortKey`, in storage and in every sync op.
  - **How it feels.** Importing or adding thousands of pages into one place gets slower. A Release build at tens of
    thousands of children may crash too.
- **Root cause.** `FractionalIndex.between(last, nil)` halves the distance to the end of the alphabet: `(da + 62) / 2`.
  Appends use up the first character's room in about six steps and then grow by one character.
- **Proposed fix (intermediate: sort order syncs, and old and new keys must interleave correctly).**
  - Appending (`b == nil`): increment instead of halving. Use the next digit of the last character, and add `"V"` only
    when it's `z`. That gives one character per 31 appends.
  - Better, a length-prefixed integer part (as in the common fractional-indexing scheme): logarithmic growth.
  - Make `midpoint` iterative either way.
  - Existing keys stay valid; they're plain strings compared byte-wise. Needs a property test (random insert and move
    sequences, keys strictly ordered) and the fuzz run.

## 14. Fixed in phase 1: a long agent answer never arrived (`bd6ca04`)

- **Numbers.** `bit import` of 1,000 files wrote all 1,021 pages in 1.1 s and then **never returned**; it was killed
  after 8–10 min. After the fix it takes 1.40–1.42 s end to end, with a 550 KB report.
- **Root cause.**
  - Accepted sockets inherit the listener's `O_NONBLOCK`.
  - `AgentSocketServer.Connection.writeAll` returned on `EAGAIN`, dropping the rest of any answer larger than the socket
    buffer.
  - The same would hit `list_tree` or `read_page` on a big vault, and MCP hosts through `bit mcp`.
- **Fix.** Wait for room with `poll`, 10 s at most. New test `socketWritesLargeAnswersWhole`, which fails without the
  fix.

## Also measured, no candidate

- **Sync** (Debug, `SyncPerfTests`):
  - a 5,000-op backlog applies in 3.8–3.9 s (0.76 ms an op);
  - a 5,000-page snapshot bootstraps in 3.8–3.9 s, with +10–11 MB;
  - 1,000 changed pages go between peers in 1.4 s.

  All linear, and memory stays small. Worth a Release measurement in phase 2 before deciding anything.
- **Idle.** Two signed-in instances with a peer connection: 0.01 % CPU, no idle wakeups over 60 s.
- **Background typing.** 2.6–2.7 / 2.2 / 2.8–3.0 ms p50, as at M9.
