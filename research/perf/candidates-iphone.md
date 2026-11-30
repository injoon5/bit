# iPhone candidates, ranked (optimization audit, phase 1)

## Scope and sources

- From the baseline in [baseline-iphone.md](baseline-iphone.md) and short `xctrace` Time Profiler traces on the iPhone 17
  Simulator (Release, symbolicated with the build's dSYM).
- The traces were deleted after the hot frames below were extracted. The aggregator scripts aren't kept.
- **Budget:** "Step work" is the main thread's time per scroll step, layout, drawing and commit included. Its budget is
  8.33 ms at 120 Hz.
- **Caveat:** Simulator Core Animation, dyld and the Mac's CPU aren't the phone's. The ranking is by what a reader
  feels, but absolute numbers need the phone.
- **Shared** means the cause is in BitKit or another layer both apps use. perf-a (Mac + shared) has the store side; see
  its candidates.

## Fixed in phase 1

**0. A big table queried the database for every row while scrolling.** Fixed in `19a81f1`.

- **Before:** a 5,000-row table swept at 7.8–8.9 ms per step (p50), with up to 76 % of steps over budget.
- **Hot frames:** `TableRowCell.fill` → `CollectionSupport.optionsMenu` → `choices` → `Store.tagSuggestions` →
  `Store.allTags()` (a GROUP BY over every tag link). That was 67 % of the sweep, run once per Tags cell configured.
- **Fix:** the select / Tags menu's options are a `UIDeferredMenuElement.uncached`, built when the menu opens.
- **After:**
  - sweep p50 1.95–1.98 ms, with 1–3 of 3,168 steps over budget;
  - p99 10.9–12.1 → 3.2–3.4 ms;
  - open 397–449 → 314–326 ms;
  - 500 rows: p50 2.9–3.0 → 1.8–2.0 ms.
- **Behavior:** unchanged, and the menu was checked on the Simulator. The options are now read when the menu opens
  rather than when the cell was last configured.

**0b. The task box image was drawn for every row of Due today and Tasks.** Fixed in `93bc6a2`.

- **Before:** two `UIGraphicsImageRenderer` images (light and dark) per row, from `BitLook.taskBox`. That was ~65 ms in
  the today trace.
- **Fix:** the asset is cached per look and size.
- **After, today's note on the 5,000-page vault (272 due, 45 shown):**
  - `viewDidLoad` 195–214 → 142–155 ms;
  - first frame 737–788 → 665–691 ms;
  - second open 594–613 → 546–557 ms.

## Ranked

### 1. Opening today's note in a big vault takes 0.55–0.7 s, every time

**Size:** intermediate. **Risk:** low.

- **Numbers:**
  - `editoropen` of today on the 5,000-page vault: 665–691 ms to the first frame (after 0b), 546–557 ms on a second
    open. The sample page takes 83–91 ms.
  - Cold launch to today is 2.31–2.32 s, against 1.70–1.80 s to the sample page on the same vault. It is 6.9 s the first
    time, when today's note is made.
- **What it means:** the page people open most is the slowest one once the vault has many dated tasks.
- **Hot frames, launch to today:**
  - `PageFooterModel.init` → `Store.observeAgenda` → `ValueConcurrentObserver.syncStart`, a synchronous first fetch on
    the main thread: about 190 ms in the trace;
  - `PageFooterView.show` → `agendaRow`, 45 rows: about 160 ms, including the task boxes fixed in 0b;
  - `EditorViewController.layoutFooter` (the footer's fitting height, Auto Layout): about 240 ms.
  - perf-a saw the same footer cost 1.4 s on the Mac.
- **Proposed fix:**
  - start the agenda observation asynchronously, so the page draws first and the footer follows a frame later, below
    the text and out of view on most pages;
  - make the agenda query select only the task fields (shared);
  - give the footer's rows a fixed height, or use a list, so its height doesn't need a fitting pass over 45 stacks.

### 2. Scrolling any page redraws every visible paragraph on each step, and bit's paragraphs cost about 2.7× a stock text view's

**Size:** intermediate (a), hard (b). **Risk:** medium (clipped drawing at a paragraph's edge).

- **Numbers:**
  - The 20k-word page's step work is p50 9.7–10.2 ms and p99 25–26 ms, with **63–66 % of 18,660 steps over 8.33 ms**.
  - The image page is p50 7.1–7.6 ms, with 37–40 % over on its first scroll.
  - A stock `UITextView` (TextKit 2) with the same text sweeps at p50 3.6 ms, with 5 % over.
- **What it means:** on a 120 Hz phone, a flick through a long note or a photo page drops frames. It reads as a slight
  roughness, the most common motion in the app.
- **Hot frames:**
  - Mostly the Core Animation commit after layout. The image page breaks down as:
    - CoreGraphics → `vImage`: 33 %;
    - `bzero` and `memmove`: 17 %;
    - CoreGraphics: 11 %.
  - These are backing stores being allocated, cleared and filled.
  - `BitLayoutFragment.draw(at:in:)`: 15 %.
  - `Attachments.prepared`: 1 %.
- **Root cause, measured with temporary counters (since removed):**
  - **Every visible fragment is redrawn on every 24 pt step.** That's 13.2 draws a step on the long note, and 15.5 on
    the image page.
    - A stock TextKit 2 `UITextView` does the same: 8.4 draws a step with a counting `NSTextLayoutFragment`.
    - So the redraw itself is UIKit's viewport layout, not something bit triggers.
  - **`BitLayoutFragment.renderingSurfaceBounds` enlarges every fragment's surface.**
    - It covers the full container width, plus `hangReach` 64 pt to the left, plus 14 pt above and below.
    - So more fragments intersect the viewport, and each backing store is larger.
    - Returning `super.renderingSurfaceBounds` instead took the long note to:
      - p50 **9.7 → 7.45 ms**;
      - p99 25 → 19 ms;
      - steps over budget 11,803 → 7,422;
      - draws per step 13.2 → 8.05.
  - The rest of the gap to stock (7.45 vs 3.6 ms) is bit's own drawing and attributes per fragment, not profiled
    further.
- **Proposed fix:**
  - **(a)** Give each fragment only the surface it needs, decided once per fragment and cached (fragments are rebuilt
    only for edited paragraphs):
    - full width only for code blocks, quote bars and table/embed lines;
    - the left reach only where a heading marker hangs (the Mac; the iPhone never hangs);
    - vertical overdraw only for lines with inline math.
    - Check every block kind for clipping, Mac and iPhone; perf-a's fragments are the same class.
  - **(b)** Find out whether UIKit's per-step redraw can be avoided, for example whether the fragment views are being
    reconfigured because a fragment's frame or surface changes. That is a deeper TextKit 2 investigation.

### 3. A cell edit in a big collection takes a third of a second to show

**Shared.** **Size:** hard. **Risk:** medium (observation semantics).

- **Numbers:** `setProp` alone takes 51–121 ms at 500 rows and **257–393 ms at 5,000 rows**. With the refresh applied
  and drawn: 107–163 ms and 386–450 ms.
- **What it means:** picking a status, ticking a checkbox or typing an author in a big table lags visibly. Every write
  anywhere also pays for every open observation (see the root cause).
- **Root cause (perf-a's Mac trace; the iPhone numbers match):**
  - Each commit runs every live `ValueObservation`'s fetch synchronously on the GRDB writer:
    `ValueConcurrentObserver.databaseDidCommit` → `fetchRecordingObservedRegion`, because `Store.start` uses
    `.tracking` on a `DatabasePool`.
  - So the write waits for `observeCollection` → `fetchRows`, which Codable-decodes every row's whole `Page`, body
    included.
- **Proposed fix (store side, perf-a or Fable):**
  - constant regions, or `.tracking` with an async fetch, so the writer doesn't wait on readers;
  - and a row fetch that selects only the row fields.

### 4. Opening a 5,000-row collection takes 250–570 ms

**Shared + iPhone.** **Size:** intermediate. **Risk:** low.

- **Numbers:**
  - Table 397–449 ms before the fix in 0, 314–326 after;
  - list 275–456 ms; gallery 250–286 ms; calendar 287–337 ms.
  - At 500 rows: 154–427 ms.
- **Hot frames:**
  - `Store.fetchRows` → `Page.init(from:)` via `FetchableRecordDecoder`: 48 % of the open window;
  - `PageText.attachments` on rows not in the row cache.
- **Proposed fix:**
  - fetch the row fields only;
  - keep the cached preview and first image keyed by `updatedAt`, as today.
  - On the iPhone, `CollectionViewController.apply` reloads the whole collection view on every snapshot. A diffable or
    reconfigure-only update would make refreshes after edits cheaper too (relayout 2–5 ms today, small).

### 5. The first page you open after launch takes about 200 ms longer than the next one

**Size:** intermediate. **Risk:** low.

- **Numbers:**
  - the 20k-word page from the Library: 364–398 ms to its first frame, against 135–193 ms the second time;
  - the sample page: 171–232 against 83–91;
  - Photos: 288–425 against 95–113.
- **What it means:** the first tap on a page after launch feels slower than all later ones.
- **Hot frames, first open:**
  - `EditorViewController.viewDidLoad` → `PageSession.init` → `BitTextView.load` → `EditorEngine.restyleAll` →
    `MarkdownStyler.apply`: about 27 ms;
  - `Store.page` / `observePage` (GRDB `Page` decode, `dynamic_cast_existential`): about 20 ms;
  - `PlaceActivity.update`: about 13 ms;
  - the rest is system time with Simulator frames unsymbolicated: `libswiftCore` (first-use type and conformance
    lookups), lazy dylib binding, and the first viewport layout.
- **Root cause:** one-time costs. `EditorPrewarm` already warms a `BitTextView` and the bar at idle after launch, but
  not:
  - the store's `Page` decode and observation path;
  - `PageSession`;
  - the footer;
  - the place activity.
- **Proposed fix:**
  - prewarm the remaining path off screen at idle: decode a page, start and cancel a `PageSession`-like observation,
    make a `PageFooterView`;
  - measure what's left with a device trace.

### 6. Library search on 5,000 pages: 31–71 ms per query, and up to 433 ms to open the field

**Mostly shared.** **Size:** easy. **Risk:** low.

- **Numbers:**
  - The results list's update is 31–37 ms for Latin and 40–46 ms for Korean and 초성. Korean without spaces is
    67–71 ms, and `#tag` is 53–56 ms.
  - Opening the field: the call 32–112 ms, the frame 129–433 ms.
- **What it means:** results lag a pause behind typing (the search waits 0.12 s for a pause, then 30–70 ms on the main
  thread). Opening search can hitch.
- **Hot frames, search window:**
  - `Store.search(_:limit:db:)`: 86 %;
  - `Store.fetchSummaries` → `PageSummary.init(from:)`: **36 %**, decoding every page summary on each search;
  - `PageText.snippet` → `looseRange`: **20 %**, for up to 400 SQL rows before `prefix(limit: 50)`;
  - `Dictionary(uniquingKeysWith:)`: 8 %;
  - the SQL: about 22 %.
  - Opening: `PageTree(App.store.summaries())` in `willPresentSearchController`, 18–33 + 24–42 ms on the main thread.
- **Proposed fix:**
  - **Shared:** fetch summaries only for the result ids, and make snippets only for the results kept.
  - **iPhone:** reuse the Library's own summaries and tree (it already observes them) instead of rereading them on
    every activation.
  - Running the search off the main thread is intermediate.

### 7. Cold launch: 1.4 s to the Library, 1.85 s to a long page (Simulator)

**Size:** unknown until measured on a phone. **Risk:** low.

- **Hot frames:**
  - `dyld_sim` loading the system's dylibs is 54 % of the launch trace, which is Simulator-only (the phone uses the
    shared cache);
  - the app's own code is a few percent.
  - After the first frame, `EditorPrewarm.run` takes about 116 ms of idle main-thread time, mostly
    `FormattingBar.init`'s glass buttons. That only matters if you tap within ~0.3–0.5 s.
- **Proposed fix:** measure launch on a device with Instruments' App Launch template (not the owner's phone). There is
  nothing to fix on the Simulator's numbers.

### 8. The image page's first scroll

**Size:** easy. **Risk:** low.

- **Numbers:** 0–12 height changes (≤ 8 pt) on the first sweep, against ~30 on the Mac. `Attachments.prepared`
  (crop, scale, round) is about 1 % on the main thread.
- **Proposed fix:**
  - nothing beyond 2;
  - prepare images off the main thread when a decode lands, if a device trace shows `prepared` higher.

### 9. App size, 60 MB

**Size:** easy to intermediate. **Risk:** decision.

- **Fonts are 27 MB.** 18 MB of them are print-only: Noto Serif KR 8.4 MB, Pretendard 5.6 MB, New Computer Modern 4 MB.
- **The binary is 31 MB**, mostly Typst.
- **Proposed fix:** an owner decision:
  - On-Demand Resources or a first-print download for the print fonts;
  - or subset Noto Serif KR to KS X 1001 Hangul.
- After perf-a's weight match (`ffbffe1`), the editor uses Nanum Bold and ExtraBold. Check whether Regular is still
  needed (print?) before dropping 3.1 MB.

### Not candidates (measured, fine)

- **Journal:** 366 days; step p99 6–7 ms, 2–11 of 6,218 steps over.
- **List and gallery at 5,000 rows:** p99 ≤ 2.7 ms.
- **Memory:** 37 MB at launch, 41–51 MB after 50 pages, flat across them.
- **IME:** correct, with no restyles while composing.
- **Keystrokes in the search field:** ≤ 4 ms.

