# Design batch A: the Mac's screens around the editor (Opus)

You are Opus on bit, a native Mac (AppKit) and iPhone (UIKit) notes app with Markdown storage. This batch fixes the
Mac findings of the design review that are outside the editor's text system. Work in your own worktree on branch
`design-a`, made from `perf` (f73a225 or later). The lead merges it.

**Ground rules:** read
`/private/tmp/claude-501/-Users-injoonoh-Desktop-bit/db61b98d-cd30-45d6-809a-b0e3cab1f24a/scratchpad/rules-perf.md`
and follow it exactly (locks, one heavy build at a time, scratch stores only, never the owner's notes or windows, no
middle dots in UI text, no accessibility or Dynamic Type work). A scratch Mac instance shares `dev.ij5.bit` defaults
with the owner's app: launch with `-BitWindowSize` (which neither reads nor saves the window frame) and check before
resizing anything.

**Read first:** `research/design-review/review.md` (the findings, D-n), `research/design-review/second-pass.md`
(S-n, with file and line for each), `research/design-review/shots.md`, `tools/README.md`.

**Do not edit** (Fable is rewriting them on branch `design`): `MarkdownStyler.swift`, `BitLayoutFragment.swift`,
`EditorTheme.swift`, `EditorEngine.swift`, `BitTextView+*.swift`, `Packages/BitKit/Sources/BitKit/Markdown/*`,
`Apps/Mac/TasksViewController.swift`, `Apps/iOS/TasksViewController.swift`, the gallery card classes (`GalleryCard`,
`CardView`, `SkeletonView` at the end of `CollectionPane+Mac.swift`; `CardCell` in `Apps/iOS/CollectionCells.swift`),
the share row of `Apps/Mac/PagePopovers.swift` (lines 111-140, `copyLink`, `showLink`) and
`Apps/iOS/PageSettingsSheet.swift`. Also leave the page footers (`PageFooterView` on both) except for item 9, and
`QuickOpenController`'s Save Search path (the `asks` agent is in both; rebase on `asks` if it has merged).
Batch B (iPhone) runs beside you: stay out of `Apps/iOS` except where an item says "shared".

One commit per item; both apps build at each; BitKit tests pass.

## Items

Each is a finding in `second-pass.md` (S-n) or `review.md` (D-n). The S-n rows give the file, the line and a
proposed fix; do that fix unless the code shows a better one, and say so in the commit.

1. **Sidebar** (S-1, S-2, S-3): the count takes the title's font (monospaced digits); a selected row's count turns
   to the emphasized text color with the title; the icon slot follows the row size style (18, 22, 26).
2. **Revert To** (S-10): a resizable sheet, 760 × 520 its minimum.
3. **Open Quickly** (S-12, S-13, S-14): a borderless `NSSearchField` (clear button; Esc clears a query before it
   closes the panel), the slab's tint re-set on an appearance change, row views reused.
4. **Icon & Color** (S-15, S-16): the Default swatch's "A" in `labelColor` on a light accent (relative luminance
   over 0.6); the selected ring 2 pt in `secondaryLabelColor`.
5. **Calendar** (S-24): hovering redraws the old and new day's rects only.
6. **Table block and value cells** (S-32, S-33): other rows reload while a cell is being edited; long text values
   truncate with an ellipsis except while editing.
7. **Filter editor** (S-34, S-35): no nested groups offered; the popover's height from the stack's fitting size.
8. **One pill for tags and page links** (D-24, D-25). Today a multi-select value is a squared stock token (a
   saturated blue block) and a page link is a rounded stock token with a chevron (`ValueCell+Mac.swift:94-98`).
   Draw them yourself when the cell isn't being edited, and keep the stock token field for editing only:
   - Tag pill: the cell's font at 0.92 of its size, medium weight; text in `controlAccentColor`; fill the accent at
     14 % (22 % in dark); height the font's line height plus 2; 7 pt of padding each side; 6 pt continuous corners;
     4 pt between pills.
   - Page link: the page's glyph (`PageIcon`) at the text's cap height, 4 pt, then the title in `labelColor`,
     medium weight, with a 1 pt underline in `tertiaryLabelColor`: the look of a page link in the text. No fill.
     Click opens the page; the existing token menu moves to the cell's context menu.
   - A pill that doesn't fit is left out whole and the row ends in a "+2" in `secondaryLabelColor` (never a pill
     cut mid-letter); the existing right-edge fade stays for one pill wider than the column.
   - The same drawing in the properties grid (`PropertiesView+Mac.swift`) and collection tables.
9. **Unlinked Mentions** (D-29, S-31, **shared**): a table row's snippet is its cells joined by spaces
   (`PageText.snippet`, `PageText.swift:218`; a BitKit test that fails without it). On the Mac the Link button
   becomes a borderless button with the `link.badge.plus` symbol in `secondaryLabelColor` at the row's trailing
   edge, title "Link" as its tooltip; it shows on hover and for the keyboard-focused row.
10. **Dates as words** (D-26, **shared**): one formatter in `Apps/Shared` (`ValueDates.words(_ iso:)`: "Oct 2" in
    this year, "Oct 2, 2025" otherwise, through `Date.FormatStyle` so it follows the locale) used wherever a date
    value is *shown* in tables, lists, the gallery's property line and the properties grid. Storage, editing,
    sorting, filtering and export keep ISO. In the list view, the trailing changed date gets the tooltip
    "Changed <date>".
11. **The name cell** (D-27): medium weight, no underline at rest; the underline shows on hover (the cell already
    tracks the pointer for its cursor).
12. **List rows** (D-33, in an active window): the row's glyph on the column's edge (x = 0, where the title and
    the view bar start), a hover fill (`quaternarySystemFill`, 6 pt corners) and the same selection the table has.
13. **Checks from the rendering audit**, fix only if still true: #18 (borders made from `cgColor` once:
    `CompletionController.swift`, `RevisionDiff.swift`, `PagePopovers.swift`; set them in `updateLayer`), #21 (the
    properties grid on a page that is only a title).

## Proof

- For every item, a real-window capture before and after (`tools/shot.sh <pid>` of a scratch instance,
  `-BitSeed YES -BitSeedM6 YES -BitSeedM7 YES -BitSeedElements YES`, `-BitWindowSize 1180x820`), **light and
  dark**, under `research/design-review/after/batch-a/`. The screen must be unlocked for an active window: take one
  capture first and check the traffic lights are colored; if the Mac is locked, say so and use what you can get.
- Items 9 and 10 are shared: build the iPhone app too, and one iPhone capture of each, light and dark (the
  Simulator through the T3 device tools, as the rules say).
- `swift test` for BitKit; the `collection` bench (`-BitBench collection -BitSeedCollection 5000`) before and
  after items 6, 8 and 10: no step slower than before by more than noise.
- Append `research/design-review/results-batch-a.md`: what changed, the captures, what you left and why, proposed
  decisions (design-a-1, …).

## Hand-over

Release every lock, quit every scratch app, delete scratch stores. Final message: head SHA, done, not done.
