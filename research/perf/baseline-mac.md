# Mac baseline (perf audit, phase 1), 2026-12-01

## Setup

- **Base.** `perf` at `efe0a62`, built Release with the audit's bench hooks (`5e6fa66`) and the base font mapping (the
  font-weight commit `ffbffe1` was reverted for this build). The bench hooks only add code paths that run under
  `-BitBench`.
- **Machine.** macOS 27.3, Xcode 27.3 beta 2, 16 GB, 120 Hz display, foreground. perf-b's Simulator was idle, and no
  build ran (perf-a held `bench`).
- **Runs.** Every row is three launches, each on a fresh copy of one seeded scratch store, given as min–max.
- **Harness.** `runbench.sh`: seed once, copy, run with `-BitBench … -BitQuitAfterBench YES`, collect the JSON.
- **Screen Time downtime (from 00:00).** Every run here was taken during downtime, 00:15–01:13, with the shield over bit's
  window.
  - **Events.** Synthesized events sent through the window had no effect:
    - `tapToCaret` clicks all landed at 0;
    - `imeReal` typed `gks`, with no IME.
  - **Event-driven numbers.** Those two are left out. The `typing`/`ime` protocol benches call `NSTextInputClient`
    directly and are unaffected.
  - **Timer-driven numbers.** Frame and timer pacing may be throttled (App Nap on an occluded window). The `tenFramesAfterMs`
    field of the new typing benches read about 1,640 ms in every run (10 × 12 ms sleeps), so it's left out.
  - **Stock benches.** These are in the range of M9's or below it. Typing is lower than M9's foreground numbers, likely
    because the shielded window draws less. **Rerun the typing and collection rows after downtime before using them as a
    before/after reference.**

## Stock benches (as at M9)

| | M9 (8800fbc, foreground) | **Base, during downtime** |
|---|---|---|
| Typing p50, Latin / Korean / structural (`typing`, detached 20k words) | 3.9–4.1 / 3.1–3.6 / 3.7–3.9 | **2.6–2.9 / 2.2–2.7 / 3.1–3.2** (p95 Latin 3.1–3.6) |
| Long note: open to first frame | 121–126 ms | **118–123 ms** (load 76–81 ms; idle full layout 160–168 ms of work) |
| Long note scroll: p99, dropped, height changes | 1.19–1.21 ms, 0, 0 | **0.9–1.2 ms, 0, 0** |
| Long note, vsync-paced scroll at 120 Hz | — | p50 8.3, p99 8.3 ms, 0.1–0.6 % dropped |
| Image page, first scroll: p99, dropped, height changes | 1.26–1.36 ms, 0, 1–2 | **0.9–1.5 ms, 0, 0–56** (largest jump 18 pt; see candidates) |
| Image page, warm scroll | — | 1.0 ms p99, 0, 0 |
| Journal (366 days): open, scroll p99, dropped | 55–57 ms, 4.3–4.4, 0 | **58–61 ms, 4.9–5.0, 0** |
| Table, 500 rows: open, p50 / p99, dropped | 287–291 ms, 2.8 / 8.7–9.2, 4 | **360–408 ms, 2.9–3.1 / 8.0–9.2, 4** |
| Table, 500, grouped with two filters | 290 ms, 2.5 / 8.9, 4 | **361–370 ms, 2.6–2.7 / 8.3–8.8, 4** |
| Table, 5,000 rows | 529 ms, 2.8 / 5.6, 4 | **608–632 ms, 2.8–3.1 / 6.2–6.4, 4–5** |
| Table, 5,000, grouped | — | 627–635 ms, p99 5.7–6.0, 4 |
| List, 500 rows | 144 ms, 0.6 / 1.9–2.3, 0 | **214–220 ms, 0.7 / 1.9–2.1, 0** |
| List, 500, grouped | — | 205–217 ms, p99 2.2–2.3, 0 |
| List, 5,000 (and grouped) | — | 484–489 ms (474–487), p99 1.3–1.5 (1.4–1.6), 0 |
| Gallery, 500 rows (and grouped) | 496–512 ms, 0.4 / 2.4–2.6, 0 | **591–609 ms (598–607), 0.3–0.4 / 1.9–2.0 (1.9–2.4), 0** |
| **Gallery, 5,000 rows** | **9.7 s**, 0.4 / 17.1, 609 of 5,919 | **13.0–13.4 s, 0.4–0.5 / 39–47 ms, 468–967 dropped of 5,919** |
| Gallery, 5,000, grouped | — | 13.2–13.9 s, p99 46.5–48.7 ms, 851–1,350 dropped |
| Calendar, 500 / 5,000 rows: open | 126–128 ms | **169–186 / 435–438 ms** |
| `collectionRows` fetch, 500 / 5,000 rows | — | **24 / 250 ms** (about 50 µs a row) |

Collection opens read 15–30 % above M9's at both sizes, and the gallery at 5,000 reads about 35 % above. The downtime
shield and two other agents' idle processes are the likely difference: no code on these paths changed since M9. Rerun
before comparing.

## New benches

| Bench | **Base** |
|---|---|
| **Launch** to the first window (`launchToWindowMs`, process start to `LaunchHooks.run`), sample vault (23 pages) | 0.8–1.3 s |
| **Launch**, 5,000-page vault: to the window / to its first drawn editor frame | **3.45–3.58 s / 3.73–3.77 s** |
| Open the 20k-word page from the sidebar (`open(id)`) to the first frame | 105–111 ms (`open` call alone 75–80 ms) |
| Open a page with 48 images (12 sections: an image at a width and a captioned gallery of three), to the first frame | 21–23 ms (thumbnails already cached by then) |
| Typing p50 in a real page (`typingpage`, saves), Latin / Korean / structural | 1.4–1.5 / 1.3–1.4 / 1.2 ms |
| Typing in a journal day, the same | 2.0–2.1 / 2.0–2.1 / 2.0–2.4 ms; Latin p95 **3.2–25.2 ms**; after the save, the main thread stalls **38–43 ms** |
| Typing on a page with a 500-row `bit-view` table, the same | 1.8 / 1.3–1.4 / 1.7–1.8 ms (p95 2.2–2.6); stall after the save 3.5–3.8 ms |
| Typing on the 48-image page, the same | 2.0–2.2 / 1.7–1.8 / 1.8–2.2 ms (p95 2.4–3.3) |
| Typing in a page of the 5,000-page vault | 1.2–1.3 ms Latin p50; stall after the save 3.4–14.6 ms |
| **A cell edit's round trip** (`setProp` on a row → store → the pane's observation → drawn), 500 rows | **282–287 ms** (the write alone 280–284 ms) |
| **A cell edit's round trip, 5,000 rows** | **1,004–1,015 ms** (the write alone 1,000–1,011 ms) |

## The 5,000-page vault (`-BitSeedPages 5000`, 5,074 pages)

| | **Base** |
|---|---|
| `summaries()` (every page's summary) | 14–15 ms |
| `Store.search`: "lantern" / "등불" / "ㄷㅂ" / "#travel" | 25 / 37 / 37 / 36 ms |
| **Open Quickly, worst keystroke** of "lantern" / "등불" / "ㄷㅂ" / "#travel" (field change → results → drawn) | **45–46 / 51–53 / 65–67 / 62–65 ms** |
| Open Quickly appearing (empty query) | 24–25 ms |
| **The tree after a title edit** (write → summaries observation → sidebar rebuilt → drawn) | **82–107 ms** |
| A saved search refreshing after an edit makes a page match | 28–33 ms |
| The hub's 200 backlinks / its unlinked mentions, fetched | 1.2–1.4 / 6.1–6.5 ms |
| Opening the hub until its footer (200 backlinks, 30 shown) is laid out | **637–665 ms** |
| **Memory** (phys_footprint) after launch, then after opening 50 pages one by one | 163–172 MB, then 127–130 MB |

## Size

| | |
|---|---|
| Mac app (Release) | **64 MB** |
| `Contents/MacOS/bit` (Typst's Rust static library is most of it; `__TEXT` 29.9 MB) | 33 MB |
| `Contents/Helpers/bit` (the CLI, with its own BitKit and GRDB) | 5.1 MB |
| Fonts (`BitTextKit_BitTextKit.bundle/…/Fonts`) | 27 MB: Noto Serif KR 2 × 4.0, Nanum Myeongjo 3 × 3.0, Pretendard 4 × 1.4, New Computer Modern 5 files 3.9, DejaVu Sans Mono 2 × 0.33 |

## Measured in the second window (02:24–02:57, still during downtime)

| | **Base** |
|---|---|
| Background typing (`tools/bench-typing.sh 3`), Latin / Korean / structural p50 | 2.6–2.7 / 2.2 / 2.8–3.0 ms (M9: 3.0–3.1 / 2.3–2.5 / 3.1–3.4) |
| **Sync, a 5,000-op backlog applied** (server pages of 1,000; `SyncPerfTests`, Debug build) | **3.84–3.89 s** (0.76 ms an op); footprint +0.9–1.0 MB |
| **Sync, bootstrapping from a 5,000-page snapshot** (Debug) | **3.82–3.93 s**; footprint +10.4–10.9 MB; the snapshot's JSON is 6.8 MB, round trip 384–414 ms |
| Peers: 1,000 changed pages exchanged (two rounds of frames, Debug) | 1.39–1.41 s; footprint +3.6–4.2 MB |
| The test process at the end | 59–61 MB |
| **`bit import` of 1,000 files** (front matter, links, tags) | **Never returned** (the CLI waited 8–10 min until killed); the pages were all written in 1.1 s. Fixed (see results): 1.40–1.42 s end to end |
| `bit search` on the 5,000-page vault, app not running (opens the database) / through the app's socket | 129–200 ms / 111–133 ms a call, about 100 ms of it the CLI process starting |
| 100 agent appends to one page (`update_page --append`, one call each) | 11 ms a call; **100 revisions, 273 KB of bodies, 100 revision ops (289 KB) in the outbox**, for a 5.5 KB page |
| **Worker `search`** on a 5,000-page vault (`wrangler dev`, local) | **43–66 ms p50** a call (`health` 4 ms); `list_tags` 55 ms; `append_daily` 36 ms |
| Idle, two scratch instances signed in to `wrangler dev` with a peer connection, 60 `top -l` samples | CPU 0.01 % average (max 0.4 %), idle wakeups 0/s; footprints 134 and 142 MB |

The sync timings run in Debug: `swift test -c release` would mean another full build. Read them as relative, and
compare later runs in the same configuration.

One store is set up differently. In the first version, all 5,000 seed pages sat under one parent, and the Debug run
crashed with a stack overflow in `FractionalIndex.midpoint` at about 2,700 children. The seed now uses 50 folders (see
candidates).
