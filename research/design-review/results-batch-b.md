# Design batch B: results (iPhone)

Opus, branch `design-b` (from `perf`, rebased onto 16dc927 after `asks` merged). The brief's items 1 to 13, plus
the owner's items that came in while it ran: "New York" set in New York (15) and the Library's Pinned merged into
Pages (14). One commit per item; the iPhone app builds at each commit, the Mac app at the shared one (6) and at the
end.

Captures are iPhone 17 Simulator (iOS 27.3, 402 pt, 3x) through the T3 device tools, on scratch stores
(`designb.sqlite`: `-BitSeed YES -BitSeedM6 YES -BitSeedM7 YES -BitSeedElements YES -BitSeedJournal 20`;
`big.sqlite`: `-BitSeed YES -BitSeedCollection 60`; `empty-b.sqlite` / `empty-c.sqlite`: nothing). All in
[after/batch-b/](after/batch-b/); "before" is the review's own shot in [shots/](shots/) unless a file is in
after/batch-b/before/ (removed in the repo cleanup; in git history) (taken on the `perf` build before this batch). PNGs over 400 KB were
reduced to 256 colors (Pillow), as the review's shots were; nothing was scaled.

## What changed

| # | Item | Commit | Before | After |
|---|---|---|---|---|
| 1 | Library: no "Pages" header over nothing; Recent dates refreshed on appear and each minute; card radius (S-17, S-18, S-19) | 3832081 | `shots/ios-library-empty-*` | `library-empty-*`, `library-*` |
| 2 | Collection table: column header pinned under the view tabs; registration once; trait registration (S-21, S-22, S-26, S-27) | fcab56c | `before/table-scrolled-light`, `shots/ios-collection-table-*` | `table-first-*`, `table-scrolled-*` |
| 3 | Calendar: 52 pt weeks, 34 pt circle, dots, height by week count, rows clear of the toolbar (D-28, S-23) | 85e45c1 | `shots/ios-collection-calendar-*` | `calendar-*`, `calendar-november-light` (six weeks, a ringed day with a dot), `calendar-november-scrolled-light` |
| 4 | Properties grid: 44 pt targets, label column fits the names, values in place (S-28, S-29, S-30) | 8d8be3e | `shots/ios-properties-*` | `properties-*` |
| 5 | One tag pill (D-24), and the owner's "left edge is weirdly rounded" | 54fa965 | `shots/ios-properties-*`, `shots/ios-collection-table-*` | `properties-*`, `pill-*` |
| 6 | Dates as words, grid and table (D-26, shared) | ab2a139 (design-a's e75be80), 044d5ee | `shots/ios-properties-*` | `properties-date-*`, `mac-collection-*` |
| 7 | Unlinked Mentions: Link as a `link.badge.plus` glyph (D-29) | e8d6972 | `shots/ios-properties-*` | `properties-*` (the footer) |
| 8 | Table cell edit: no 20 pt shift (D-30) | 1a6c609 | `shots/ios-table-cell-edit-light` | `table-cell-rest-light`, `table-cell-edit-light` |
| 9 | Blank journal day: "Write about today" (D-31) | 6643b0d | `shots/ios-journal-empty-*` | `journal-empty-*`, `journal-focused-light`, `journal-typed-light` |
| 10 | Save Search in the results' header (D-32) | 6a684f3 | `shots/ios-search-*` | `search-*`, `search-saved-light` |
| 11 | Print or Export: the font choice always shows, with a reason when off (owner) | 8179f56 | `before/print-*`, `before/print-rendered-light-asks` | `print-*`, `print-report-*` |
| 12 | Icon & Color sheet (owner) | b2be80f | `before/icon-page-*` | `icon-page-*`, `icon-library-light` |
| 13 | Day arrows at the bottom trailing edge (owner) | d111e47 | the owner's screenshot | `daybar-*` |
| 14 | Library: Pinned merged into Pages, a pin at the row's end, fading titles, equal header gaps (owner) | 9a5781e | `library-*` (item 1) | `library-pinned-*`, `library-headers-light` |
| 15 | "New York" in New York (owner) | 2721af8 | `print-light`, the Aa sheet | `newyork-aa-light`, `newyork-print-light` |

Details are in each commit message. The parts worth knowing:

- **S-19 can't be done as proposed.** No public API gives the inset-grouped radius: `UIBackgroundConfiguration.listCell()`
  and a list cell's default and current background configurations all say 0, and no view or layer in the list
  carries the rounding (walked on the Simulator). The 26 pt stays, as one named constant the card and its lift
  preview share.
- **S-22 was already fine**: the right-edge fade is in place on first show in the `perf` build too (cropped and
  compared). Nothing changed for it.
- **S-27's second place** (`CollectionCells.swift:417`) is `CardCell`, which Fable is rewriting; left to it.
- **D-30's cause** was our own `revealEditingCell`: it widened the cell's rect by the text margin, but
  `scrollRectToVisible` already keeps a rect clear of the content insets (which are that margin), so the first
  column scrolled to -40 instead of -20. Logged on the Simulator, fixed by revealing the cell's own rect.
- **Item 11's covered templates** in the owner's screenshot: the floating download/share pill is the photo viewer's
  toolbar around a contact sheet (its frame crosses the screenshot's edge), not bit's. The real bug was the font
  control squeezed to a hairline once a preview rendered: the preview image's intrinsic height won at equal
  priority (750). The preview gives way now.
- **Item 12**: the color row was an orthogonal scroller that ran off the edge mid-swatch; colors (36 pt) and
  symbols (48 pt, flexible spacing) sat on two column sets; the symbols, in `UIListContentConfiguration.cell()`,
  sat leading-aligned so the glyph wasn't centered on its selection square; and it opened at the medium detent
  with the grid cut off. Now one seven-column grid, centered marks, the Mac picker's selection (a ring for the
  color, a filled disc for the symbol), and a detent as tall as its content.

## Tests and benches

- `swift test` for BitKit at 2721af8: 100 tests in 23 suites pass. The iPhone app builds at every commit; the
  Mac app at 044d5ee (the shared dates commit) and at the head.
- Benches on the iPhone 17 Simulator, plain `simctl launch`, `perf` build before (the lead's 2967994 build)
  against this branch after, interleaved A/B/A/B (Spotlight was indexing at 130 % CPU throughout, so the runs
  are noisy both ways):

| Bench | Before (2 runs) | After (2 runs) |
|---|---|---|
| `collection`, 500-row table: open | 453, 223 ms | 194, 227 ms |
| sweep step p50 / p99 | 1.99 / 6.5, 1.98 / 7.7 ms | 2.06 / 7.1, 2.01 / 6.6 ms |
| steps over 8.33 ms | 3, 4 | 4, 2 |
| cell edit, store to drawn | 98, 94, 107; 103, 75, 85 ms | 104, 92, 110; 87, 111, 82 ms |
| `journal`, 366 days: first layout / first frame | 176 / 267, 208 / 294 ms | 100 / 159, 214 / 292 ms |
| step p50 / p99 | 0.16 / 5.8, 0.18 / 6.2 ms | 0.16 / 5.9, 0.15 / 5.7 ms |

  No number is worse than before by more than the run-to-run spread. The pinned column header invalidates
  only its own view on a vertical scroll, so the table's sweep keeps its p50.

## Left, and why

- **Smallest and largest iPhones** (item 11): the rules allow only the existing iPhone 17 Simulator. The print
  sheet has no fixed height but the 160 pt template row; the preview takes what is left.
- **Pretendard in Pretendard** (item 15): only New York was asked for; Pretendard stays in the system face, which
  it nearly matches on screen.
- **The Mac's table cells** still show ISO dates in my Mac capture (`mac-collection-table-*`): they are batch A's
  (`ValueCell+Mac`, a45bdd4 on `design-a`). The Mac's list rows show words already through the shared
  `CollectionSupport.text` (`mac-collection-list-*`). The Mac captures are `-BitSnapshot`s: the screen was
  locked, so `tools/shot.sh` found no window.
- **One mistake of mine**: one iPhone build (20:18) ran while design-a held `build`; it finished, but it broke
  the one-build rule. Every later build went through a script that waits for the lock.
- **Merge notes**: `Sheets.swift` (the Icon & Color call sites) was resolved against `asks` in the rebase;
  `PageSettingsSheet.swift` (Fable's) has one change, the New York tile's name; `ValueDates.swift` and its
  `CollectionSupport.text` line are design-a's e75be80, cherry-picked unchanged.

## Proposed decisions

- **design-b-1**: Library cards keep a fixed 26 pt radius (no API reads the list's); revisit if a later SDK
  exposes it.
- **design-b-2**: Properties grid targets: a tap anywhere in the rows goes to the nearest row's label or value,
  plus 5 pt above and below the grid (44 pt targets can't all fit on 34 pt rows without overlapping).
- **design-b-3**: Calendar dots are the accent color, not each row's icon color (the brief's "in the tint").
- **design-b-4**: Print or Export: Report and Speech keep the control visible but off, with "Report sets its own
  font." under it (the Mac hides the row; the owner asked for the choice to be always visible on the phone).
- **design-b-5**: Library pinned rows: the pin sits before the chevron (the trailing accessory slot), as the Mac
  puts it where counts sit; a pinned page's subpages show under it at the top and not again in the tree.
- **design-b-6**: The Icon & Color sheet opens at a fixed detent of 74 pt (its bar, measured) plus the grid,
  rather than reading the bar's height at run time.
