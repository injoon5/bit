# Design batch B: the iPhone's screens around the editor (Opus)

You are Opus on bit, a native Mac (AppKit) and iPhone (UIKit) notes app with Markdown storage. This batch fixes the
iPhone findings of the design review that are outside the editor's text system. Work in your own worktree on branch
`design-b`, made from `perf` (f73a225 or later). The lead merges it.

**Ground rules:** read
`/private/tmp/claude-501/-Users-injoonoh-Desktop-bit/db61b98d-cd30-45d6-809a-b0e3cab1f24a/scratchpad/rules-perf.md`
and follow it exactly (locks, one heavy build at a time, scratch stores only, the one existing iPhone 17 Simulator
through the T3 device tools, never the owner's real iPhone, no middle dots in UI text, no accessibility or Dynamic
Type work).

**Read first:** `research/design-review/review.md` (the findings, D-n), `research/design-review/second-pass.md`
(S-n, with file and line for each), `research/design-review/shots.md`, `tools/README.md`.

**Do not edit** (Fable is rewriting them on branch `design`): `MarkdownStyler.swift`, `BitLayoutFragment.swift`,
`EditorTheme.swift`, `EditorEngine.swift`, `BitTextView+*.swift`, `Packages/BitKit/Sources/BitKit/Markdown/*`,
`Apps/iOS/TasksViewController.swift`, `Apps/Mac/TasksViewController.swift`, `CardCell` in
`Apps/iOS/CollectionCells.swift`, `Apps/iOS/PageSettingsSheet.swift`. Leave the sheets' backgrounds and the page
footers' task rows alone (the `asks` agent has them). Batch A (Mac) runs beside you: stay out of `Apps/Mac` and of
the `+Mac` files.

One commit per item; both apps build at each; BitKit tests pass.

## Items

Each is a finding in `second-pass.md` (S-n) or `review.md` (D-n). The S-n rows give the file, the line and a
proposed fix; do that fix unless the code shows a better one, and say so in the commit.

1. **Library** (S-17, S-18, S-19): no "Pages" header over nothing (leave the section out when empty); a Recent
   card's relative date refreshed on appear and once a minute while the Library is on screen; the cards' corner
   radius read from the list's own background configuration.
2. **Collection table** (S-21, S-22, S-26, S-27): the column header pinned under the view tabs once scrolled past;
   the right-edge fade in place after the first layout; supplementary classes registered once;
   `registerForTraitChanges` instead of `traitCollectionDidChange` (there and in `CollectionCells.swift:417`).
3. **Calendar** (D-28, S-23). The month is a fixed 550 pt cell of six 74 pt week rows that are almost all empty
   (`CollectionCalendar.swift:43`), and the chosen day's rows start under the floating toolbar.
   - Week rows 52 pt: the day number in a 34 pt circle (today filled with the tint, the chosen day ringed), and
     under it up to three 5 pt dots in the tint for the day's pages (a fourth and more: three dots).
   - The month cell's height follows its week count (five or six rows).
   - The chosen day's title, its rows and New Page come right after the month and scroll clear of the toolbar
     (bottom inset = the toolbar's height plus 12).
4. **Properties grid** (S-28, S-29, S-30): rows stay 34 pt but each label and value has a 44 pt high hit area; the
   label column as wide as the longest name, up to 40 % of the width; a value change updates that value's view in
   place (rebuild only when the schema changes).
5. **One pill for tags** (D-24), in `TagPills` (`PropertiesViews.swift:251-300`), which the grid, the table and the
   embeds all draw with: the text at 0.92 of the cell's font size, medium weight, in the tint color; fill the tint
   at 14 % (22 % in dark); height the font's line height plus 2; 7 pt of padding each side; 6 pt continuous
   corners; 4 pt between pills. A pill that doesn't fit is left out whole and the row ends in "+2" in
   `secondaryLabel`. (Batch A draws the same pill on the Mac.)
6. **Dates as words** (D-26, **shared**): wherever a date value is *shown* (the properties grid, collection table,
   list and gallery lines), "Oct 2" in this year and "Oct 2, 2025" otherwise, through `Date.FormatStyle`. Storage,
   editing, sorting, filtering and export keep ISO. Batch A adds `ValueDates.words(_ iso:)` in `Apps/Shared` for
   this; if it isn't on your base, add exactly that file (same name and signature) so the merge is trivial.
7. **Unlinked Mentions** (D-29): the Link button becomes a plain button with the `link.badge.plus` symbol in
   `secondaryLabel`, 44 pt target, at the row's trailing edge. (The pipes in a mention's snippet are batch A's
   shared fix; don't redo it.)
8. **A table cell being edited** (D-30): the table no longer moves 20 pt right while a cell is open
   (`TableView+iOS.swift`; find what changes the scroll view's inset or offset when the field becomes first
   responder, and keep the field inside the cell's own rect).
9. **A blank journal day** (D-31): today's day, when it has no text, shows "Write about today" in `tertiaryLabel`
   at the first text line's origin, in the editor's body font (`BitLook.bodySize`). A label the day's cell owns
   and lays over its editor (you can't edit the text view's files); it hides as soon as the day has text or a
   composition begins, and it lets touches through. Other blank days show nothing.
10. **Save Search** (D-32): not a card of its own above the results (`SearchResultsViewController.swift:53-60`,
    the `saveItem` row). It becomes a small trailing button in the results section's header (`plus.magnifyingglass`
    and "Save Search", subheadline, tint color, 44 pt target), shown while the query is not empty and not already
    saved.

## Proof

- For every item, an iPhone 17 Simulator capture before and after (the T3 device tools, a scratch store seeded
  `-BitSeed YES -BitSeedM6 YES -BitSeedM7 YES -BitSeedElements YES -BitSeedJournal 20`, and an empty store for
  items 1 and 9), **light and dark**, under `research/design-review/after/batch-b/`.
- Item 6 is shared: build the Mac app too, and one Mac capture of a collection table, light and dark
  (`tools/shot.sh <pid>` of a scratch instance with `-BitWindowSize 1180x820`).
- `swift test` for BitKit; the iPhone `collection` bench before and after items 2, 5 and 6, and `journal` before
  and after item 9: no number worse than before by more than noise.
- Append `research/design-review/results-batch-b.md`: what changed, the captures, what you left and why, proposed
  decisions (design-b-1, …).

## Hand-over

Release every lock, shut the Simulator down, delete scratch stores. Final message: head SHA, done, not done.
