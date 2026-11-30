# iPhone baseline (optimization audit, phase 1)

2026-12-01, iPhone 17 Simulator (iOS 27.3), Xcode 27.3 beta 2, Release.

## Builds

- **Existing benches:** `perf` at `efe0a62`, unchanged.
- **New hooks:** `efe0a62` plus perf-a's seed `4333153` (`-BitSeedPages`) and the hooks `bd575dd`.
  - These are `launch`, `search`, `memory`, the image page's first sweep, and the collection sweep, filter and
    cell-edit round trip.
  - The hooks only read state; the one line added to a measured path is the collection's `onApply?()`, which is nil
    outside the bench.

## How it was run

- **Lock and quiet machine:** `bench` was held throughout. Nothing heavy ran meanwhile, and the display stayed awake.
- **Stores:** each launch used a scratch store in the app's `tmp/`.
- **Runs:** every bench ran three times; a cell gives the range.
- **Raw data:** the JSON is in [bench-iphone/](bench-iphone/), in the `base-*` files.

**Launches are plain** (`simctl launch`; the bench writes `tmp/bit-bench.json`). A first round under
`simctl launch --console-pty` read 10–15 % slower on the first editor open, and several seconds slower on cold launch, so
it was thrown away and everything was rerun.

**Two kinds of numbers:**

- **Display-link sweeps.** These are frame intervals from the Simulator's display link, which runs at 60 Hz here, so
  their p50 is 16.67 ms.
- **Step work.** The main thread's time per scroll step: scroll, layout, drawing, and the Core Animation commit
  (`CATransaction.flush`). Compare it with the phone's 8.33 ms at 120 Hz.

The Simulator's Core Animation and dyld aren't the phone's, so treat absolute numbers as relative.

## Editor

| | Result |
|---|---|
| Long note (20,920 words, 1,052 lines): `load` / first frame | 29.5–31.1 ms / 79–272 ms (parse 1.9, style 26.8–28.5) |
| Long note: full layout in idle chunks, work / wall | 161 ms / 214–216 ms |
| Long note: display-link sweep, dropped / height changes | 1–14 of 1,867 / 0 |
| Long note: tap to caret at 50 / 90 / 99 % | 24/24, 24/24, 24/24 in one run; at 99 % the other two runs found nothing to test (tested 0, the sweep's bottom position) |
| Long note: ⌘↓ caret visible before full layout | 2 of 3 runs (as in M0; after full layout always) |
| Korean IME around hidden markers | Text correct, 0 restyles while composing, all runs |
| **Long note: step work while scrolling** (from the profile below; `-BitPage long -BitBench pagescroll`, 18,660 steps) | **p50 9.7–10.2 ms, p99 25–26 ms, 63–66 % of steps over 8.33 ms** |

## Opening a page (`editoropen`)

| Page | First editor of the process: viewDidLoad / first frame | Second editor: first frame |
|---|---|---|
| Sample page | 52.7–60 / 171–232 ms | 83–91 ms |
| **20k-word page, from the Library** | 61–76 / **364–398 ms** | 135–193 ms |
| Photos (48 images) | 74–171 / 288–425 ms | 95–113 ms |

The first focus after the first open (keyboard and bar) takes 511–725 ms to its frame, then 137–171 ms. Most of that is
the system keyboard.

## Today's note on the 5,000-page vault

- **What it holds:** 272 tasks due, 45 rows shown in Due today.
- **Measured late,** on `19a81f1` (the hooks build plus the Tags-menu fix, which doesn't touch this path).
- **Raw files:** `before-today-open-*` and `vault-launch-*`.

| | Result |
|---|---|
| `editoropen` (by its title), first editor: viewDidLoad / first frame | 195–214 / 737–788 ms |
| Second editor: viewDidLoad / first frame | 177–193 / 594–613 ms |
| Cold launch to today / to the sample page, same vault | 2,306–2,323 / 1,699–1,802 ms (6,935 ms the first time, while today's note is made) |

## Cold launch (`launch`, process start to the first screen's first frame)

| First screen | Time | Footprint then |
|---|---|---|
| Library | 1,418–1,525 ms | 27 MB |
| Sample page | 1,622–1,681 ms | 57 MB |
| 20k-word page | 1,845–1,896 ms | 81 MB |

On the Simulator, more than half of this is `dyld_sim` loading the system's dylibs without the shared cache (profile
below). The app's own code before the first frame is small. A real launch number needs the phone, which this audit may
not touch.

## Image page ("Photos": 48 images, 24 captions, 6,606 pt)

| | Result |
|---|---|
| Step work (2 s after opening): p50 / p95 / p99 / max | 7.1–7.25 / 15.3–16.2 / 19.3–20.3 / 28–61 ms; 11.9–13.4 % of steps dropped a 120 Hz frame |
| First scroll (sweep starts 0.3 s after opening): p50 / p99 | 7.1–7.6 / 18.4–20.3 ms; **538–587 of 1,452–1,476 steps (37–40 %) over 8.33 ms** |
| First downward sweep: height changes / largest jump | 0–12 / ≤ 8 pt (the Mac's ~30 is not seen here) |

## Journal (366 days)

| | Result |
|---|---|
| First layout / first frame | 152–238 / 206–310 ms |
| Step work p50 / p99, steps over 8.33 ms | 0.18 / 6.1–7.1 ms, 2–11 of 6,218 |
| Display-link sweep dropped | 109–188 of 3,736 |

## Collections

- **Columns:** open to appeared, ms | relayout after the text grows a line, ms | sweep step work down the whole view at
  40 pt, p50 / p99 ms and steps over 8.33 ms | cell edit round trip (a row's Author written with `setProp` until the
  screen has applied the refresh and drawn it), ms.
- **Grouped** is by Status. **Filtered** means two filters matched by Any (Status is not Gone, Pages > 0; every row
  passes), as on the Mac.

### 500 rows

| View | Open | Relayout | Sweep p50 / p99, over 8.33 | Edit: `setProp` / applied / drawn |
|---|---|---|---|---|
| Table | 233–427 | 2.2–2.5 | 2.9–3.0 / 7.6–8.6, 3–6 of 540 | 54–92 / 54–92 / 107–163 |
| Table, grouped | 232–275 | 2.2–2.4 | 2.7 / 7.5–7.7, 4 | 59–121 / 68–84 / 118–158 |
| Table, filtered | 253–263 | 2.0–2.4 | 2.9–3.1 / 7.6–9.2, 4–7 | 57–86 / 67–86 / 115–162 |
| Table, grouped and filtered | 220–245 | 1.8–2.0 | 2.7–3.0 / 7.9–8.3, 4–5 | 52–80 / 55–80 / 113–147 |
| List | 163–178 | 4.6–5.0 | 1.2 / 2.6–2.9, 1 of 843 | 58–89 / 61–78 / 96–141 |
| List, grouped | 160–170 | 4.6–6.0 | 1.2 / 2.5–3.3, 1–2 | 50–90 / 53–83 / 80–140 |
| List, filtered | 164–173 | 4.7–4.8 | 1.2 / 2.4–2.5, 1 | 54–79 / 52–79 / 75–124 |
| Gallery | 166–168 | 1.2–1.5 | 0.3 / 1.5, 2 of 1,238 | 59–82 / 61–85 / 84–145 |
| Gallery, grouped | 167–170 | 1.3–1.6 | 0.3 / 1.5–1.6, 1–2 | 49–69 / 51–71 / 76–107 |
| Gallery, filtered | 154–170 | 1.2–1.4 | 0.3 / 1.4–1.6, 2 | 47–67 / 49–69 / 73–124 |
| Calendar | 205–210 | 2.3–2.5 | (one screen) | 51–91 / 51–81 / 68–101 |

### 5,000 rows

| View | Open | Relayout | Sweep p50 / p99, over 8.33 | Edit: `setProp` / applied / drawn |
|---|---|---|---|---|
| **Table** | 397–449 | 3.3–5.1 | **7.8–8.9 / 10.9–12.1, 739–2,386 of 3,168** | **279–393 / 279–296 / 386–429** |
| Table, grouped | 394–541 | 3.6–4.1 | 7.6–9.0 / 11.1–14.4, 589–2,323 of 3,171 | 260–325 / 270–325 / 400–433 |
| Table, filtered | 393–455 | 3.4–3.9 | 8.6–9.2 / 12.0–12.9, 1,766–2,415 | 264–290 / 274–298 / 403–450 |
| Table, grouped and filtered | 403–569 | 3.3–4.4 | 7.6–8.5 / 10.5–12.5, 543–1,829 | 266–295 / 273–298 / 382–428 |
| List | 298–456 | 4.8–5.5 | 1.2–1.3 / 2.0–2.3, 1 of 4,924 | 269–326 / 272–313 / 298–339 |
| List, grouped | 289–309 | 4.4–5.9 | 1.2–1.3 / 2.2–2.5, 2 | 268–330 / 272–334 / 290–373 |
| List, filtered | 275–293 | 4.2–4.9 | 1.2–1.3 / 2.0–2.7, 1–2 | 263–292 / 268–297 / 296–348 |
| Gallery | 267–276 | 1.2–1.4 | 0.3 / 1.3–1.4, 2 of 7,213 | 264–280 / 267–284 / 294–334 |
| Gallery, grouped | 250–285 | 1.3–1.4 | 0.3 / 1.3–1.5, 1–2 | 273–304 / 277–309 / 296–356 |
| Gallery, filtered | 269–286 | 1.2–1.4 | 0.3 / 1.3–1.5, 2 | 269–312 / 272–312 / 297–336 |
| Calendar | 287–337 | 2.1–2.5 | (one screen) | 274–298 / 277–297 / 294–345 |

The table's sweep at 5,000 rows is fixed in this phase. The 500- and 5,000-row table numbers after the fix are in
[results-iphone-phase1.md](results-iphone-phase1.md).

## Library search on 5,000 pages (`-BitSeedPages 5000`, 5,074 pages with the samples)

- **Opening the field:** the call takes 32–112 ms and the first frame 129–433 ms. Reading every summary costs 18–33 ms
  and building the page tree 24–42 ms.
- **Typing:** each key costs 0.4–3.8 ms; the search itself runs after a 0.12 s pause.

Each query shows medians of five runs:
- the store's search;
- with the title fuzzy match;
- the results list's whole update (search, snapshot, layout).

| Query | Results | Store | With fuzzy | List update |
|---|---|---|---|---|
| `lantern` | 50 | 24–28 ms | 28–33 | 31–36 |
| `le` (short, LIKE) | 50 | 26–27 | 31 | 34–35 |
| `lantern notes` | 50 | 27–28 | 33–35 | 36–37 |
| `등불` | 50 | 34–35 | 38–39 | 40–42 |
| `커피를마시고` (Korean, spaces ignored) | 50 | 60–64 | 67–69 | 67–71 |
| `ㄷㅂ` (초성) | 50 | 38–39 | 41–42 | 44–46 |
| `#travel` | 50 | 37 | 41–42 | 53–56 |

`searchdismiss` (closing the search on the sample store): the call takes 1.5–4.4 ms, with one outlier of 111 ms; the
largest frame is 16.7–50 ms, and 0–2 frames drop.

## Memory (`vmmap --summary`, physical footprint)

- **Workload:** the 5,000-page vault with the samples.
- **At launch:** 37.0–37.8 MB.
- **After the 50 longest pages:** they are opened one after another (pushed, drawn, popped), the long note first. The
  footprint is then 41.1–51.3 MB.
- **Peak:** 93 MB, while the long note is open.
- **The in-process numbers agree:** 36.7–37.3, 49.5–50.1 right after, and 40.9–41.5 after 3 s. That's flat across the
  50 pages (48–50 MB every 10 pages), so no leak per page.

## App size (Simulator build, arm64)

- **Total:** 60 MB, as at M9.
- **The `bit` binary: 31 MB.** `__TEXT` is 29.8 MB, mostly Typst, linked statically.
- **Fonts: 27 MB.**
  - Nanum Myeongjo Regular, Bold and ExtraBold: 9.4 MB, for the editor.
  - Noto Serif KR Medium and Bold: 8.4 MB, for print.
  - Pretendard (four cuts): 5.6 MB, for print.
  - New Computer Modern with Math: 4 MB, for print math.
  - DejaVu Sans Mono: 0.7 MB.
- **Assets.car:** 2.3 MB.
