# Perf audit, phase 1: Mac (perf-a), 2026-12-01

Branch `perf-a` from `perf` (`efe0a62`). This covers the baseline, profiles, a ranked candidate list and the small fixes.

The owner narrowed the scope during the run: "perf does just performance for now". The two rendering bugs, the
sideways-scroll wobble and the friction walk moved to the rendering track. The font-weight match was already done, so it
stays as committed.

## Documents

- [baseline-mac.md](baseline-mac.md): every Mac bench, three runs each, with how and when they were taken.
- [candidates-mac.md](candidates-mac.md): ranked, each with its numbers, hot frames, root cause, fix size and risk. The
  top five for phase 2 are at the top.
- [handoff-rendering-mac.md](../archive/briefs/perf-handoff-rendering-mac.md): what perf-a found on the embed-height and image-reveal bugs,
  plus two uncompiled check hooks, for the rendering track.

## Caveat: Screen Time downtime

Every Mac number was taken between 00:15 and 02:57, during downtime, with the shield over bit's window.

- **Invalid.** Benches that send events through the window had no effect: `tapToCaret` clicks and real-keyboard IME.
  They're left out.
- **Low.** The direct `NSTextInputClient` typing benches read lower than M9's foreground numbers.
- **High.** Collection opens read 15–35 % higher.
- **Fix comparisons.** These ran interleaved (base, fix, base, fix…) in one window, so they compare fairly with each
  other. Absolute values should be rerun outside downtime before they become phase 2's reference.

## Baseline (headline numbers; the full table is in baseline-mac.md)

| | Base |
|---|---|
| Typing p50, Latin / Korean / structural (detached 20k words; background script) | 2.6–2.9 / 2.2–2.7 / 3.1–3.2; background 2.6–2.7 / 2.2 / 2.8–3.0 ms |
| Typing in a journal day | p50 2.0–2.4 ms, **p95 up to 25 ms, 38–43 ms main-thread stall after each save** |
| Typing next to a 500-row `bit-view` / on a 48-image page / in a 5,000-page vault | p50 1.8 / 2.0–2.2 / 1.2–1.3 ms |
| Launch to the window: sample vault / **5,000-page vault** | 0.8–1.3 s / **3.45–3.58 s** |
| Open the 20k-word page / a 48-image page, to the first frame | 105–111 / 21–23 ms |
| Long note scroll p99; image page's first scroll height changes | 0.9–1.2 ms; **0–56** (intermittent) |
| Journal (366 days): open, scroll p99 | 58–61 ms, 4.9–5.0 ms |
| Table 500 / 5,000: open, scroll p99, dropped | 360–408 / 608–632 ms, 8–9 / 6 ms, 4 / 4–5 |
| **Gallery 5,000: open, scroll p99, dropped** | **13.0–13.4 s, 39–47 ms, 468–967 of 5,919** |
| **A cell edit's round trip, 500 / 5,000 rows** | **282–287 ms / 1.00–1.02 s** |
| Open Quickly's worst keystroke on 5,000 pages (lantern / 등불 / ㄷㅂ / #tag) | 45–46 / 51–53 / 65–67 / 62–65 ms |
| A title edit until the sidebar is drawn (5,000 pages) | 82–107 ms |
| Opening a page with 200 backlinks until its footer is laid out | 637–665 ms |
| Memory after launch on 5,000 pages, then after opening 50 pages | 163–172 MB, then 127–130 MB |
| Sync (Debug): 5,000-op backlog / 5,000-page snapshot / 1,000 pages between peers | 3.8–3.9 s / 3.8–3.9 s / 1.4 s; footprint +1 / +11 / +4 MB |
| `bit import` of 1,000 files / `bit search` on 5,000 pages | **never returned** / 111–200 ms a call (about 100 ms is process start) |
| 100 agent appends to one page | 11 ms a call; **100 revisions, 273 KB**, for a 5.5 KB page |
| Worker `search` on 5,000 pages (`wrangler dev`) | 43–66 ms a call (`health` 4 ms) |
| Idle, two instances with sync and a peer | 0.01 % CPU, 0 idle wakeups/s |
| Mac app size | 64 MB: 33 MB binary (mostly Typst), 27 MB fonts, 5.1 MB CLI |

## What was fixed (each about 10 lines or fewer, measured interleaved, base vs fix, three rounds)

| Commit | Fix | Before | After |
|---|---|---|---|
| `acf765c` | `Store.search` fetches only its matches' summaries (not all 5,000), and makes snippets only for the results kept | search: lantern 23.4–23.9, 등불 33.8–36.6, ㄷㅂ 34.1–35.2, #travel 33.5–34.0 ms. Open Quickly's worst key: 46–47 / 47–51 / 61–67 / 57–64 ms. Saved-search refresh 30–34 ms | **7.7–8.0, 15.0–15.3, 11.8–13.9, 6.5–7.0 ms. Open Quickly: 25–26 / 30–31 / 34–37 / 30–33 ms. Refresh 13–17 ms** |
| `b02ba93` | `Store.datedRows` (Tasks and the agenda, run by the observations on every commit) reads summaries and `props`, not whole pages | cell edit at 5,000 rows: 966–972 ms to commit | **692–699 ms** (500 rows: too noisy to call, base 126–259 vs 228–239) |
| `e8bde80` | `PageFooterView` solves its height once per content and width | hub (200 backlinks) open to footer: 626–656 ms. Launch on 5,000 pages to the window: 3.34–3.40 s | **227–254 ms. 2.18–2.77 s** |
| `bd6ca04` | The agent socket writes long answers whole (accepted sockets are non-blocking; `EAGAIN` dropped the rest) | `bit import` of 1,000 files: never returned | **1.40–1.42 s**; new test `socketWritesLargeAnswersWhole` fails without it |

- **Unchanged.** Typing, scrolling and the tree observation, which those paths don't touch.
- **Tests.** BitKit's 90 tests pass, the 40-seed fuzz included. Both apps build at HEAD (Mac Release; iOS Release for the
  Simulator).

## The owner's UI to-do: Nanum and New York at one weight (`ffbffe1`, done before the scope change)

`BitFonts.nanumName(for:)` now cascades New York at 500 or below to Nanum Myeongjo Bold, and at 600 or above to
ExtraBold. Before, it was Regular, and Bold only from 600.

- **Why.** Measured at 17 pt, Nanum Regular at the 0.93 cascade scale has 69 % of New York's stem width. Bold has 92 %,
  and Apple's SF + SD Gothic pairing sits at 83 %.
- **Font files.** Unchanged, and print keeps its own faces.
- **Captures.** Real window captures with `tools/shot.sh`, own PID, taken before downtime, in `captures/`:

  | | Before | After |
  |---|---|---|
  | Light | ![](captures/font-before-light.png) | ![](captures/font-after-light.png) |
  | Dark | ![](captures/font-before-dark.png) | ![](captures/font-after-dark.png) |

  Each shows a title, body, a heading, a small heading, bold, italic, bullets, a task and a quote, with mixed Korean and
  Latin on every line.
  - Korean now reads at Latin's weight.
  - In dark mode, Korean reads a touch heavier, because light text blooms.
- **iPhone.** perf-b has the SHA, to check the iPhone.

## Dropped by the scope change

- **The sideways-scroll wobble and the friction walk.** Not started.
- **The two rendering bugs** (the embed height after a view switch; text under an image line going blank). Read in code,
  not reproduced or fixed. The likely root cause of the embed bug, a cross-write of `embedHeights` in `layoutEmbeds`, is
  in [handoff-rendering-mac.md](../archive/briefs/perf-handoff-rendering-mac.md).

## New bench hooks (`5e6fa66`, `2d92403`)

- **Mac `-BitBench`:** `launch`, `openpage`, `typingpage`, `typingjournal`, `typingembed`, `typingimages`, `celledit`,
  `vault`, `memory` (`Apps/Mac/MacBench+Audit.swift`).
- **Shared seed `-BitSeedPages N`** (`Store.seedVault`): N pages under 50 folders, Latin and Korean, tags; 1 in 25 links
  to "Vault hub". perf-b uses it too.
- **BitKit:** `BIT_PERF=1 swift test --filter SyncPerfTests`.
- **Harness.** The scripts used (seed once, copy per run, interleaved A/B, attached `xctrace`) aren't committed: they
  hold absolute scratch paths.
  - `tenFramesAfterMs`, in the typing benches, is unreliable during downtime.
  - A bench that quits while a save is in flight can hang in `terminate` (`terminateLater` from inside the bench task),
    so the harness `kill -9`s once the report is out. A Mac quit from the menu isn't affected.

## Notes for the lead

- **Shared store fixes.** perf-b confirmed the commit-time observation fetch on the iPhone (`setProp` takes 257–393 ms
  at 5,000 rows there). It leaves the store side to perf-a or Fable.
- **Lock overlap.** At 23:22 perf-a ran one incremental Mac build while perf-b's `build` line was up (a misread of the
  locks file). Every later build waited for the line to clear.
- **Cleanup.** Scratch stores, traces, `wrangler dev` state and the copied apps are deleted. No locks are held, and
  nothing perf-a started is running.
