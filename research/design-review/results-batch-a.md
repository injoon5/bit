# Design batch A: the Mac's screens around the editor (results)

Opus, branch `design-a` (from `perf` at 16dc927, the `asks` merge). The brief: `research/archive/briefs/design-batch-a-mac.md`
on `design` (the findings D-n in `review.md`, S-n in `second-pass.md`). Four items from the owner came in mid-batch and
went first (§2). Captures are real windows of a scratch instance (`tools/shot.sh <pid>`, `-BitSeed YES -BitSeedM6 YES
-BitSeedM7 YES -BitSeedElements YES -BitWindowSize 1180x820`), light and dark, under
[after/batch-a/](after/batch-a/): `before/` from the `perf` build, `after/` from this branch. The screen was unlocked,
so these windows are active (colored traffic lights), unlike the review's shots.

## 1. What changed, item by item

| Item | Commit | What you see now |
|---|---|---|
| 1. Sidebar (S-1, S-2, S-3) | 046ee21 | The count copies the title's font once AppKit sets it for the row size (monospaced digits by a font descriptor); on an emphasized selection it takes `alternateSelectedControlTextColor` with the title; the icon slot is 18, 22 or 26 pt by the row size style. |
| 2. Revert To (S-10) | 19b8ff5 | The sheet is resizable, 760 × 520 its minimum; the rows already followed the width. |
| 3. Open Quickly (S-12, S-13, S-14) | 657b161 | A borderless `NSSearchField` with its clear button (its own magnifier left out, ours is larger); Esc empties a query, then closes. The glass tint is resolved again on an appearance change. Row views are reused by identifier. asks-1's Save Search path is untouched (`-BitShow quicksave` passes). |
| 4. Icon & Color (S-15, S-16) | 53d044b | The Default swatch's "A" is dark (the light appearance's label color, black at 85 %) on an accent whose relative luminance is over 0.6, white otherwise. `labelColor` itself turns white in dark, where a yellow accent still needs a dark A, so the brief's `labelColor` became its light value. The selected ring is 2 pt `secondaryLabelColor`. |
| 5. Calendar (S-24) | ca77d46 | Hover invalidates only the day left and the day entered (`draw` already skipped days outside the dirty rect). |
| 6. Table block, value cells (S-32, S-33) | 67cb0de | While a cell (or header) is edited, an update from elsewhere reloads every cell whose text changed except the one being typed in; an update that reorders a sorted table still waits for the edit to end. A text value's field isn't scrollable at rest, so it ends in "…"; single-line mode still scrolls it while editing. |
| 7. Filter editor (S-34, S-35) | e850e2a | See §2, owner 3: no nested groups (list mode), height from the layout's fitting size. |
| 8. One pill (D-24, D-25) | 1aca272 | `PillsView` (BitTextKit) draws a multi-select's tags and a page link's pages at rest, one view per cell; the token field is shown, filled and focused only on a click, and goes away when editing ends (resigning included). Tag: the cell's font at 0.92, medium, accent text on the accent at 14 % (22 % dark), line height + 2 tall, 7 pt padding, 6 pt continuous corners, 4 pt apart. Page: its glyph at the cap height, 4 pt, the title medium in `labelColor` over a 1 pt `tertiaryLabelColor` underline, no fill; a click opens it, a right-click on it offers Open "…" (elsewhere the table's own menu). What doesn't fit is left out whole and the row ends in "+N"; a first item wider than the column fades out before the edge (or before "+N"). Tables and the properties grid share `ValueCell`, so both draw it. |
| 9. Unlinked Mentions (D-29, S-31, shared) | 188d812 | BitKit: `PageText.plain(readable:)` reads a table row as its cells joined by spaces; search snippets and mention contexts use it, a mention's place in its context counted the same way. Test `tableRowMentionsReadAsCells` (fails without the change). Previews and the search index keep their text: a share page's `<meta description>` is pinned by the HTML goldens, so that stayed out (design-a-2). Mac: Link is a borderless `link.badge.plus` in `secondaryLabelColor` at the row's trailing edge, tooltip "Link", shown on hover or while it has the keyboard focus (it stays in the key view loop). |
| 10. Dates as words (D-26, shared) | e75be80, a45bdd4 | `ValueDates.words` ("Oct 2" this year, "Oct 2, 2025" otherwise, `Date.FormatStyle`, cached per day) in **BitTextKit**, not `Apps/Shared`: the Mac's cells live in BitTextKit, which can't see `Apps/Shared`, and both apps import it. `CollectionSupport.text` shows dates in words (lists, gallery lines, the iPhone grid); the Mac's date button too (tables, properties grid). A list row's trailing date is the changed date in words with the tooltip "Changed <date>". Storage, editing, sorting, filtering and export keep ISO. design-b took the formatter from e75be80. |
| 11. The name cell (D-27) | 3c9c7cc | Medium weight, no underline at rest; the underline (`tertiaryLabelColor`) shows while the pointer is over the cell (its own tracking area). |
| 12. List rows (D-33) | 3c9c7cc | Plain style (the inset style padded the rows 22 pt in and down): the glyph sits on the column's edge, where the title and the view bar start; `ListRowView` draws a hover fill (`quaternarySystemFill`) and the selection (selected content background, emphasized or not), both 6 pt continuous corners across the row, which reaches 8 pt past the column each side; the row's quieter labels turn to the selected text color. One commit with item 11 (their hunks interleave). |
| 13. Audit #18, #21 | (see below) | #18 is already fixed: all three borders are set in `updateLayer` or `viewDidChangeEffectiveAppearance` (`CompletionController.swift:310`, `RevisionDiff.swift:242`, `PagePopovers.swift:485`). #21 was still true: on a page that is only a title (with properties) the grid was left at the view's top-left corner, over the title bar, its names and values on top of each other. `layoutTitleAccessory` hung it off line 1's fragment, and on such a page line 1 is the text's empty end, which has no fragment. Now it hangs under the title's fragment, above the empty last line that fragment holds, at the same distance as on a normal page. The only change in `BitTextView+Shared.swift` (Fable's file, with Fable's go-ahead): that one function. |

## 2. The owner's items (mid-batch, before the rest)

| Owner item | Commit | What changed, and the check |
|---|---|---|
| 1. Pinned and Pages as one section | 9150438, 849a307 | No Pinned section: the pinned pages (with their subpages) are Pages' first rows, in pin order, and not repeated at their place in the tree. A `pin.fill` in `secondaryLabelColor` sits at the row's trailing edge, in the slot counts use (count first, then pin; no row has both today); a click unpins and the row slides back to its place (removal and insertion animate for a pin toggled here, from the pin or the menu). Any title too long for its row fades out over its last 24 pt (a gradient mask, only while cut and not renamed) before the slot. Pinned rows drag out but don't move in the tree (as the old shortcuts); a drop among them lands after them; drops elsewhere go among the page's real siblings. Check: `-BitShow sidebartree` with new pin and unpin steps, rows match the model at every step. |
| 2. List too far from the bar, indented | 3c9c7cc | Item 12's plain style: the list's rows start where the gallery's cards do (36 pt under the bar's top, the table's header 32) and its glyphs on the column's edge, like the table's names. |
| 3. Filter popover "looks broken" | e850e2a | The editor is in list mode: no compound row, so the rows share one background and aren't indented, and no nested groups (S-34). All / Any is a stock popup with "of the following are true" above the rows, on their edge. The content is one opaque surface (`windowBackgroundColor`), so the gallery no longer shows through. The Filter button's tooltip is off while the popover is open. |
| 4. Smarter sideways scroll lock | 34ff427 | One rule in BitTextKit, `ScrollAxisLock`: the first 3 pt decide; while a sideways gesture goes on, once the recent vertical travel (older steps fading to 80 %) is 10 pt or more and twice the sideways, the page takes it; never back within a gesture; momentum keeps the axis it ended on. Mac `SidewaysScroller` (the table block's and a collection table's scroll view): holds a gesture's first events until the axis is known, then sends a vertical gesture to the page whole (its stretch and momentum intact), keeps a sideways one, and moves the page directly for the rest of one that turned. iPhone `SidewaysScrollView`: the start as before; a drag that turns vertical holds the scroller's x and moves the page, which glides on at the lift (normal deceleration, a step per frame). |

Scroll checks, Mac, real trackpad events on the scratch window (`tools/swipe.swift`, now with an optional second stretch
for a turning swipe) with `-BitShow sideways` logging the page's y and each scroller's x:

| Swipe (pixels per event) | Over | Page y | Table x | Before this change |
|---|---|---|---|---|
| sideways (−10, 0) × 20 | table | −70 → −70 | 0 → 300 | same |
| diagonal (−3, −12) × 24 | table | −70 → 428 | 0 → 0 | page −70 → −70, table 0 → 107 |
| steep (−5, −12) × 24 | table | −70 → 419 | 0 → 0 | |
| sideways then down (−10, 0) × 6, (−1, −14) × 24 | table | −70 → 467 | 0 → 148 | |
| down then sideways (0, −12) × 10, (−12, 0) × 10 | table | −70 → 260 | 0 → 0 | |
| down (−2, −12) × 24 | gallery embed | −70 → 429 | 0 → 0 | |

## 3. Captures and numbers

In [after/batch-a/](after/batch-a/), `before/` (the `perf` build of 15:49; the commits after it touch sync, the agenda
and Open Quickly's Save Search, none of these screens' drawing) and `after/` (this branch), each light and dark:

| Capture | Items |
|---|---|
| `sidebar-today-*` | 1 (Today selected: its count on the selection), owner 1 (Pages with the pinned pages first) |
| `revisions-*` | 2 (the sheet; resizable now) |
| `quickopen-*` | 3 (the search field's clear button) |
| `icon-*` | 4 (the selected ring, visible in dark now; the Default swatch's A changes only on a light accent, which this Mac doesn't use) |
| `calendar-*` | 5 (nothing visible: the hover redraws two days) |
| `table-*` | 6, 8 (tag pills), 10 (dates in words), 11 (the name cell) |
| `list-*`, `gallery-*` | 10 (the changed date), 12 and owner 2 (rows from the column's edge, at the gallery's top) |
| `filters-*` | 7 and owner 3 |
| `properties-*` | 8 (tag pills, the page link), 9 (mentions without pipes; Link shows on hover), 10 |
| `after/pills-editing-dark`, `after/pills-edited-dark` | 8: a click on the Tags cell gives the token field with the caret; a click away brings the pills back |
| `owner/sidebar-pins-*` | owner 1: a short and a long pinned title, the pin on the trailing edge, the long one fading before it |
| `before/audit21-title-only-light`, `after/audit21-fixed-*` | 13: audit #21, the grid on a title-only page: at the window's corner, then under the title |

The `collection` bench (`-BitBench collection -BitSeedCollection 5000`, the 5,000-row table, items 6, 8 and 10 in its
cells), five runs each, alternated, `bench` held. Two runs of `after` (2, 3) and the first `before` landed on a busy
machine (fetch and sort ×3, 20 to 50 % dropped frames) and are left out; the clean runs:

| | open to laid out (ms) | fetch | sort and filter | scroll p50 | p95 | p99 | dropped |
|---|---|---|---|---|---|---|---|
| before (runs 2 to 5) | 307, 276, 285, 275 | 13 to 14 | 16 to 18 | 2.5 to 3.0 | 4.8 to 5.2 | 5.5 to 5.9 | 0.1 % |
| after (runs 1, 4, 5) | 306, 277, 277 | 14 to 15 | 17.5 to 18.8 | 2.5 to 3.0 | 4.9 to 5.1 | 5.6 to 6.3 | 0.1 % |

No step is slower than before beyond the run-to-run spread. (The pills draw in one view per cell, and the token field is
no longer filled while scrolling; the date words are cached per day.)

## 4. Left, and why

- **S-15's dark A** isn't in a capture: this Mac's accent is blue (luminance 0.2); I didn't change the system accent.
- **S-33**: no capture of a long value (the seed has none); the field truncates at rest and scrolls while editing by
  single-line mode.
- **iPhone**: see §6.
- **The brief's "before" Mac build** is `perf` as built at 15:49 (the `asks` merge came at 18:00, touching sync, the
  agenda and Save Search, nothing these screens draw).

## 5. Proposed decisions

- **design-a-1**: the shared date formatter lives in BitTextKit (`ValueDates`), not `Apps/Shared`, because the Mac's
  value cells are in BitTextKit.
- **design-a-2**: a table row reads as its cells in search snippets and mention contexts only. Previews (Recent cards,
  list rows' second line, a share page's description) still show the pipes; changing them changes shipped share HTML
  (the goldens). Worth doing as its own small change.
- **design-a-3**: the Default swatch's dark "A" is black at 85 % in both appearances (the light label color), since
  `labelColor` is white in dark.
- **design-a-4**: tag pills and page links in a cell leave the token field's Tab stop: a multi-select or page cell is
  reached by a click, as before mostly; Tab from the previous field skips it while it's not editing.
- **design-a-5**: pinned rows in the merged Pages section don't move in the tree by dragging (they did not in the
  Pinned section either); their pin order is the tree's order, as the Pinned section had it.

## 6. iPhone (shared items and the owner's scroll rule)

Built from this branch (iPhone 17 Simulator, iOS 27.3, a scratch store, driven with the T3 device tools).

- **D-29** (`iphone/properties-*`): the Unlinked Mentions' lines read "The Remains of the Day Kazuo Ishiguro …", no pipes
  (the shared `PageText` change). The Link button's look on the iPhone is design-b's.
- **D-26**: on this branch alone the iPhone's own date cells (the properties grid's date button, the table's date cell)
  still show ISO; they don't go through `CollectionSupport.text`, and they're design-b's (it calls `ValueDates.words`
  there, taken from e75be80). Lists, gallery lines and the grid's read-only values take the words from here. No
  separate iPhone capture: the screens that show a date are design-b's.
- **Owner 4**, `-BitShow sideways` (its log is the page's y and each scroller's x), swipes with `agent-device`:

| Swipe | Over | Page y | Scroller x |
|---|---|---|---|
| sideways (300 → 80, level) | table | −116 → −116 | table −20 → 689 |
| up, slightly sideways (200,400 → 160,200) | table | −116 → 564 | table stays 689 |
| sideways (300 → 80, level) | gallery embed | −116 → −116 | gallery −20 → 566 |
| up, slightly sideways (200,640 → 170,440) | gallery embed | −116 → 548 | gallery stays 566 |

  A swipe that *turns* (sideways, then down) can't be made with `agent-device` (its swipes and pans are straight
  lines), so the iPhone's hand-over is unchecked by a real gesture; the rule is the one the Mac's turning swipes pass
  (§2), and the iPhone's start (velocity at the touch) is unchanged.
