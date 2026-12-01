# iPhone results, optimization audit phase 1 (perf-b)

- **Date:** 2026-12-01.
- **Branch:** `perf-b` from `perf` at `efe0a62`.
- **Machine:** iPhone 17 Simulator (iOS 27.3), Release.

**Scope change.** Mid-phase, the owner narrowed perf to performance only. These moved to the rendering track, and none
of them is in this branch's code:

- the iPhone UI to-dos (sideways-scroll wobble, Settings and Aa glass, swipe down on images, the font-weight check);
- the lead's embed and image-reveal checks;
- the seamless/friction walk.

What reading the code showed for them is in [handoff-rendering-iphone.md](../archive/briefs/perf-handoff-rendering-iphone.md).

## Commits

| Commit | What |
|---|---|
| `4333153` | perf-a's `-BitSeedPages N` (the shared 5,000-page vault), cherry-picked so both platforms measure the same vault |
| `bd575dd` | iPhone audit benches (below) and tools/README |
| `19a81f1` | Fix: a select or Tags cell's menu lists its options when it opens (the 5,000-row table) |
| `93bc6a2` | Fix: the task box image is drawn once per look and size (Due today, Tasks) |
| (docs) | This report, [baseline-iphone.md](baseline-iphone.md), [candidates-iphone.md](candidates-iphone.md), the handoff note, raw JSON in [bench-iphone/](bench-iphone/) |

## New benches (`-BitBench …`, tools/README)

- **`launch`:** process start (the kernel's start time) to the first screen's first frame. Use it with `-BitPage` or the
  Library.
- **`search`:** the Library search on a `-BitSeedPages 5000` vault: opening the field, seven queries (Latin, short,
  two words, Korean, Korean without spaces, 초성, `#tag`) and keys typed one by one.
- **`memory`:** the footprint at launch, then after opening the 50 longest pages one after another, and after a settle.
- **`pagescroll`:** now reports the first downward sweep's height changes and steps over 8.33 ms. With
  `-BitBenchFirstScroll YES`, it starts 0.3 s after the page opens.
- **`collection`:**
  - now adds a 40 pt sweep's step work down the whole view;
  - and three cell edits' round trip: `setProp`, then the refresh applied, then drawn;
  - `-BitBenchFiltered YES` adds two Any filters.

The 20k-word page from the Library is `-BitBench editoropen -BitPage long`.

**Run benches with plain `simctl launch` and read `tmp/bit-bench.json`.** `--console-pty` slows the app: it added
10–15 % to the first editor open and seconds to cold launch.

## Baseline (summary; full tables in [baseline-iphone.md](baseline-iphone.md))

| | Result (3 runs) |
|---|---|
| Cold launch to first frame: Library / sample / 20k-word page | 1.42–1.52 / 1.62–1.68 / 1.85–1.90 s (Simulator dyld is over half) |
| First editor of the process, first frame: sample / 20k-word page / Photos | 171–232 / 364–398 / 288–425 ms (second open: 83–91 / 135–193 / 95–113) |
| 20k-word page step work while scrolling | p50 9.7–10.2 ms, 63–66 % of steps over 8.33 ms |
| Image page step work: p50 / p99; first scroll over 8.33 ms | 7.1–7.6 / 18–20 ms; 37–40 % of steps |
| Image page first sweep: height changes | 0–12 (≤ 8 pt) |
| Journal (366 days): first layout, step p99 | 152–238 ms, 6.1–7.1 ms |
| 500 rows, open: table / list / gallery / calendar | 233–427 / 163–178 / 166–168 / 205–210 ms |
| 5,000 rows, open: table / list / gallery / calendar | 397–449 / 298–456 / 267–276 / 287–337 ms |
| 5,000-row table sweep p50, steps over 8.33 ms | 7.8–8.9 ms, 739–2,386 of 3,168 (list 1.2 ms, gallery 0.3 ms) |
| Cell edit round trip, drawn: 500 / 5,000 rows | 68–163 / 290–450 ms (`setProp` alone 47–121 / 257–393) |
| Search, 5,000 pages, list update: Latin / Korean / no spaces / 초성 / `#tag` | 31–37 / 40–42 / 67–71 / 44–46 / 53–56 ms |
| Opening the search field (5,000 pages): call / frame | 32–112 / 129–433 ms |
| Memory: launch / after 50 pages / peak (`vmmap`) | 37 / 41–51 / 93 MB, flat across the 50 |
| App size | 60 MB: binary 31, fonts 27 (18 of them print-only), assets 2.3 |
| Today's note on the 5,000-page vault (272 due): first frame, first / second open | 737–788 / 594–613 ms (launch to it 2.31–2.32 s) |

## Fixed, with before and after

### Tags and select menus are built when they open

The table configured each row's Tags menu by reading every tag in the store.

| | Before (`bd575dd`) | After (`19a81f1`) |
|---|---|---|
| 5,000-row table: sweep p50 / p99 | 7.8–8.9 / 10.9–12.1 ms | **1.95–1.98 / 3.4 ms** |
| 5,000-row table: steps over 8.33 ms | 739–2,386 of 3,168 | **1–3** |
| 5,000-row table, grouped: sweep p50, over | 7.6–9.0 ms, 589–2,323 | **1.76–1.78 ms, 2** |
| 5,000-row table: open | 397–449 ms | **314–322 ms** |
| 5,000-row table: edit drawn | 386–429 ms | 309–344 ms (`setProp` unchanged, 2 above) |
| 500-row table: sweep p50 / p99 | 2.9–3.0 / 7.6–8.6 ms | **1.99 / 6.5–6.7 ms** |
| 500-row table: open | 233–427 ms | 224–449 ms (noise) |

- **Checked on the Simulator:** a Status cell's menu shows its title, the checked option, the others and New Option….
  Choosing Reading moved the row (To read 166 → 165).
- **Mac:** unaffected. The change is in the iOS branch of `CollectionSupport.optionsMenu`. perf-a confirmed the Mac's
  Tags token field never calls it while scrolling.

### The task box image is drawn once per look and size

Due today and Tasks drew two images (light and dark) for every row.

| Today's note on the 5,000-page vault (272 due, 45 shown) | Before (`19a81f1`) | After (`93bc6a2`) |
|---|---|---|
| First open: viewDidLoad / first frame | 195–214 / 737–788 ms | **142–155 / 665–691 ms** |
| Second open: viewDidLoad / first frame | 177–193 / 594–613 ms | **127–146 / 546–557 ms** |

The boxes look the same: a screenshot of Due today was checked on the Simulator. The rest of the footer cost is
candidate 1.

No other fix met the phase-1 bar (small, clearly safe, measured). Every other item is ranked in the candidates.

## Candidates

The ranked list, with hot frames, root causes, sizes and risks, is in [candidates-iphone.md](candidates-iphone.md).
The top five:

1. **Opening today's note in a big vault takes 0.55–0.7 s, every time.**
   - The footer's agenda is fetched synchronously on the main thread, and its 45 rows go through an Auto Layout fitting
     pass.
   - Cold launch to today takes 2.3 s, against 1.7 s for the sample page.
2. **Scrolling redraws every visible paragraph on every step**, and bit's enlarged `renderingSurfaceBounds` makes each
   redraw bigger.
   - The 20k-word page is 9.7–10.2 ms p50 per step, with 63–66 % over budget.
   - Plain surfaces measured 7.45 ms; a stock text view is 3.6 ms.
3. **Cell edit round trip: 0.3–0.45 s at 5,000 rows** (shared). Observation fetches run synchronously on the GRDB
   writer.
4. **Opening a 5,000-row collection: 250–570 ms** (shared + iPhone). Full `Page` decodes for every row, and a full
   reload on every snapshot.
5. **The first page opened after launch is ~200 ms slower than later ones.** The prewarm misses the store, session and
   footer path.

Next is search on 5,000 pages (6), at 31–71 ms per query and up to 433 ms to open the field (mostly shared).

## Process notes

- **Profiling:** short `xctrace` traces (Time Profiler, ≤ 25 s) of launch, the 20k-word page's first open, the 5,000-row
  table, the image page and search.
  - They were symbolicated with the build's dSYM, aggregated by window, then deleted.
  - Simulator runtime frames stay unsymbolicated.
- **Temporary experiments (removed before committing):**
  - fragment draw counters;
  - a stock `UITextView` with a counting fragment;
  - a switch for plain rendering surfaces.
  - Their JSON is kept as `bench-iphone/exp-*.json`.
- **Locks:** `bench` was shared with perf-a in turns: perf-b 23:25–23:51 and 00:08–00:15, perf-a 00:15–01:33, perf-b
  01:33–02:24. Every compile held `build`.
- **Late measurements:** the today-footer check and its fix were measured at 03:00–03:07, between other agents' builds,
  holding `bench`. A scratch Mac app of `fable-render` was running then; it was idle.
