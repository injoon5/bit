# Design review: screenshots

Every screen, sheet and Markdown element of bit on both platforms, light and dark, for Fable's design review (branch
`sweep`). Names: `<platform>-<screen-or-element>-<light|dark>[-<width>].png`.

- **iPhone**: the iPhone 17 Simulator (iOS 27.3), 402 pt wide, captured at 3x with the T3 device tools
  (`agent-device screenshot --pixel-density 3`), on scratch stores: `sweep.sqlite` seeded with `-BitSeed YES -BitSeedM6 YES
  -BitSeedM7 YES -BitSeedElements YES -BitSeedJournal 20`, and an empty `empty.sqlite` for the empty states.
- **Mac**: real windows of a scratch instance captured with `tools/shot.sh <pid>` (ScreenCaptureKit, that process only),
  at two window widths: `wide` (1180 × 820 pt) and `narrow` (760 × 820 pt), `-BitWindowSize`, at 2x. The Mac was locked
  (loginwindow frontmost) while these were taken, so **every Mac window is drawn in its inactive state** (gray traffic
  lights, gray selection, unfocused controls); the app can't take focus while the screen is locked. Popovers that reach
  past the window were taken with padding. None of the Mac shots use `-BitSnapshot`.
- PNGs over 400 KB were reduced to 256 colors (Pillow; no pngquant here); nothing was scaled.
- Trimmed in the repo cleanup (2026-12-01) to the shots the review and its results cite; the full set is in git history.
- There is no board view: a collection's kinds are table, list, gallery and calendar (a grouped gallery is the board-like one).

## iPhone

| Shot | What it shows | How |
|---|---|---|
| [ios-aa-dark.png](shots/ios-aa-dark.png) | The page's Aa sheet (font, width, share link, counts) (dark) | tap Aa |
| [ios-aa-light.png](shots/ios-aa-light.png) | The page's Aa sheet (font, width, share link, counts) (light) | tap Aa |
| [ios-collection-calendar-dark.png](shots/ios-collection-calendar-dark.png) | The Bookshelf as a month calendar (dark) | `-BitCollectionKind calendar` |
| [ios-collection-calendar-light.png](shots/ios-collection-calendar-light.png) | The Bookshelf as a month calendar (light) | `-BitCollectionKind calendar` |
| [ios-collection-find-dark.png](shots/ios-collection-find-dark.png) | Find in Page on a collection page whose text runs below the screen (dark) | ⋯ ▸ Find in Page, type "zebra" |
| [ios-collection-find-light.png](shots/ios-collection-find-light.png) | Find in Page on a collection page whose text runs below the screen (light) | ⋯ ▸ Find in Page, type "zebra" |
| [ios-collection-gallery-dark.png](shots/ios-collection-gallery-dark.png) | The Bookshelf as a gallery grouped by Tags ("Shelf") (dark) | `-BitCollectionKind gallery` |
| [ios-collection-gallery-light.png](shots/ios-collection-gallery-light.png) | The Bookshelf as a gallery grouped by Tags ("Shelf") (light) | `-BitCollectionKind gallery` |
| [ios-collection-menu-dark.png](shots/ios-collection-menu-dark.png) | The collection page's ⋯ menu (dark) | tap ⋯ |
| [ios-collection-menu-light.png](shots/ios-collection-menu-light.png) | The collection page's ⋯ menu (light) | tap ⋯ |
| [ios-collection-table-dark.png](shots/ios-collection-table-dark.png) | The Bookshelf as a table, grouped by Status ("By status") (dark) | `-BitPage Bookshelf -BitCollectionKind table` |
| [ios-collection-table-light.png](shots/ios-collection-table-light.png) | The Bookshelf as a table, grouped by Status ("By status") (light) | `-BitPage Bookshelf -BitCollectionKind table` |
| [ios-elements-2-dark.png](shots/ios-elements-2-dark.png) | Inline styles (bold, italic, strike, highlight, code, web link, page link, tag, dates), lists, nesting, tasks (dark) | scrolled |
| [ios-elements-2-light.png](shots/ios-elements-2-light.png) | Inline styles (bold, italic, strike, highlight, code, web link, page link, tag, dates), lists, nesting, tasks (light) | scrolled |
| [ios-elements-3-dark.png](shots/ios-elements-3-dark.png) | Tasks, quotes (one line, multi-line, nested), callout, code block, table, rule, image (dark) | scrolled |
| [ios-elements-3-light.png](shots/ios-elements-3-light.png) | Tasks, quotes (one line, multi-line, nested), callout, code block, table, rule, image (light) | scrolled |
| [ios-journal-empty-dark.png](shots/ios-journal-empty-dark.png) | The journal on an empty store: today, blank (dark) | fresh store |
| [ios-journal-empty-light.png](shots/ios-journal-empty-light.png) | The journal on an empty store: today, blank (light) | fresh store |
| [ios-library-empty-dark.png](shots/ios-library-empty-dark.png) | The Library on an empty store: Today, Tasks, Journal and a bare "Pages" header (dark) | fresh store, no seed |
| [ios-library-empty-light.png](shots/ios-library-empty-light.png) | The Library on an empty store: Today, Tasks, Journal and a bare "Pages" header (light) | fresh store, no seed |
| [ios-page-menu-dark.png](shots/ios-page-menu-dark.png) | The editor's ⋯ menu (before the fix in this branch: Revert To and Move to Trash scrolled out of sight) (dark) | tap ⋯ |
| [ios-page-menu-light.png](shots/ios-page-menu-light.png) | The editor's ⋯ menu (before the fix in this branch: Revert To and Move to Trash scrolled out of sight) (light) | tap ⋯ |
| [ios-properties-dark.png](shots/ios-properties-dark.png) | A collection row's page: the properties grid and Unlinked Mentions (dark) | `-BitPage "The Remains"` |
| [ios-properties-light.png](shots/ios-properties-light.png) | A collection row's page: the properties grid and Unlinked Mentions (light) | `-BitPage "The Remains"` |
| [ios-revisions-dark.png](shots/ios-revisions-dark.png) | Revert To: the diff sheet against an older version (dark) | `-BitShow revert` |
| [ios-search-dark.png](shots/ios-search-dark.png) | The Library search for "sync": Save Search, then results with snippets (dark) | `-BitShow search -BitQuery sync` |
| [ios-search-empty-dark.png](shots/ios-search-empty-dark.png) | The search with no results ("zzqx") (dark) | `-BitShow search -BitQuery zzqx` |
| [ios-search-empty-light.png](shots/ios-search-empty-light.png) | The search with no results ("zzqx") (light) | `-BitShow search -BitQuery zzqx` |
| [ios-search-light.png](shots/ios-search-light.png) | The Library search for "sync": Save Search, then results with snippets (light) | `-BitShow search -BitQuery sync` |
| [ios-table-cell-edit-light.png](shots/ios-table-cell-edit-light.png) | A table cell being edited in place (the table moves about 20 pt right while it is open) (light) | tap a cell in "Markdown elements" |
| [ios-tasks-dark.png](shots/ios-tasks-dark.png) | Tasks, grouped Overdue / Today / Upcoming (dark) | `-BitShow tasks` |
| [ios-tasks-empty-dark.png](shots/ios-tasks-empty-dark.png) | Tasks on an empty store (dark) | fresh store, `-BitShow tasks` |
| [ios-tasks-empty-light.png](shots/ios-tasks-empty-light.png) | Tasks on an empty store (light) | fresh store, `-BitShow tasks` |
| [ios-tasks-light.png](shots/ios-tasks-light.png) | Tasks, grouped Overdue / Today / Upcoming (light) | `-BitShow tasks` |
| [ios-tasks-menu-dark.png](shots/ios-tasks-menu-dark.png) | A task's context menu (Open, Mark as Done, Reschedule) (dark) | touch and hold a task |
| [ios-tasks-menu-light.png](shots/ios-tasks-menu-light.png) | A task's context menu (Open, Mark as Done, Reschedule) (light) | touch and hold a task |
| [ios-tasks-reschedule-dark.png](shots/ios-tasks-reschedule-dark.png) | Reschedule open in the task's menu: Today, Tomorrow, Next Week, Pick Date… (dark) | then tap Reschedule |
| [ios-tasks-reschedule-light.png](shots/ios-tasks-reschedule-light.png) | Reschedule open in the task's menu: Today, Tomorrow, Next Week, Pick Date… (light) | then tap Reschedule |

## Mac

| Shot | What it shows | How |
|---|---|---|
| [mac-aa-dark-wide.png](shots/mac-aa-dark-wide.png) | The Aa popover (font, width, share, Focus Mode, counts) (dark, wide) | `-BitShow settings`, 220 pt padding |
| [mac-aa-light-wide.png](shots/mac-aa-light-wide.png) | The Aa popover (font, width, share, Focus Mode, counts) (light, wide) | `-BitShow settings`, 220 pt padding |
| [mac-collection-calendar-dark-narrow.png](shots/mac-collection-calendar-dark-narrow.png) | The Bookshelf as a month calendar (dark, narrow) | `-BitCollectionKind calendar` |
| [mac-collection-calendar-dark-wide.png](shots/mac-collection-calendar-dark-wide.png) | The Bookshelf as a month calendar (dark, wide) | `-BitCollectionKind calendar` |
| [mac-collection-calendar-light-narrow.png](shots/mac-collection-calendar-light-narrow.png) | The Bookshelf as a month calendar (light, narrow) | `-BitCollectionKind calendar` |
| [mac-collection-calendar-light-wide.png](shots/mac-collection-calendar-light-wide.png) | The Bookshelf as a month calendar (light, wide) | `-BitCollectionKind calendar` |
| [mac-collection-gallery-dark-narrow.png](shots/mac-collection-gallery-dark-narrow.png) | The Bookshelf as a gallery grouped by Tags (dark, narrow) | `-BitCollectionKind gallery` |
| [mac-collection-gallery-dark-wide.png](shots/mac-collection-gallery-dark-wide.png) | The Bookshelf as a gallery grouped by Tags (dark, wide) | `-BitCollectionKind gallery` |
| [mac-collection-gallery-light-narrow.png](shots/mac-collection-gallery-light-narrow.png) | The Bookshelf as a gallery grouped by Tags (light, narrow) | `-BitCollectionKind gallery` |
| [mac-collection-gallery-light-wide.png](shots/mac-collection-gallery-light-wide.png) | The Bookshelf as a gallery grouped by Tags (light, wide) | `-BitCollectionKind gallery` |
| [mac-collection-list-dark-narrow.png](shots/mac-collection-list-dark-narrow.png) | The Bookshelf as a list (dark, narrow) | `-BitCollectionKind list` |
| [mac-collection-list-dark-wide.png](shots/mac-collection-list-dark-wide.png) | The Bookshelf as a list (dark, wide) | `-BitCollectionKind list` |
| [mac-collection-list-light-narrow.png](shots/mac-collection-list-light-narrow.png) | The Bookshelf as a list (light, narrow) | `-BitCollectionKind list` |
| [mac-collection-list-light-wide.png](shots/mac-collection-list-light-wide.png) | The Bookshelf as a list (light, wide) | `-BitCollectionKind list` |
| [mac-collection-table-dark-narrow.png](shots/mac-collection-table-dark-narrow.png) | The Bookshelf as a table (a grouped named view) (dark, narrow) | `-BitPage Bookshelf -BitCollectionKind table` |
| [mac-collection-table-dark-wide.png](shots/mac-collection-table-dark-wide.png) | The Bookshelf as a table (a grouped named view) (dark, wide) | `-BitPage Bookshelf -BitCollectionKind table` |
| [mac-collection-table-light-narrow.png](shots/mac-collection-table-light-narrow.png) | The Bookshelf as a table (a grouped named view) (light, narrow) | `-BitPage Bookshelf -BitCollectionKind table` |
| [mac-collection-table-light-wide.png](shots/mac-collection-table-light-wide.png) | The Bookshelf as a table (a grouped named view) (light, wide) | `-BitPage Bookshelf -BitCollectionKind table` |
| [mac-elements-1-dark-narrow.png](shots/mac-elements-1-dark-narrow.png) | "Markdown elements" top: paragraphs (Latin, Korean, mixed), headings 1 to 6, inline styles, lists (dark, narrow) | `-BitPage "Markdown elements"` |
| [mac-elements-1-dark-wide.png](shots/mac-elements-1-dark-wide.png) | "Markdown elements" top: paragraphs (Latin, Korean, mixed), headings 1 to 6, inline styles, lists (dark, wide) | `-BitPage "Markdown elements"` |
| [mac-elements-1-light-narrow.png](shots/mac-elements-1-light-narrow.png) | "Markdown elements" top: paragraphs (Latin, Korean, mixed), headings 1 to 6, inline styles, lists (light, narrow) | `-BitPage "Markdown elements"` |
| [mac-elements-1-light-wide.png](shots/mac-elements-1-light-wide.png) | "Markdown elements" top: paragraphs (Latin, Korean, mixed), headings 1 to 6, inline styles, lists (light, wide) | `-BitPage "Markdown elements"` |
| [mac-elements-2-dark-narrow.png](shots/mac-elements-2-dark-narrow.png) | "Markdown elements" middle: tasks, quotes, callout, code, table, rule, image (dark, narrow) | `-BitScrollFraction 0.4` |
| [mac-elements-2-dark-wide.png](shots/mac-elements-2-dark-wide.png) | "Markdown elements" middle: tasks, quotes, callout, code, table, rule, image (dark, wide) | `-BitScrollFraction 0.4` |
| [mac-elements-2-light-narrow.png](shots/mac-elements-2-light-narrow.png) | "Markdown elements" middle: tasks, quotes, callout, code, table, rule, image (light, narrow) | `-BitScrollFraction 0.4` |
| [mac-elements-2-light-wide.png](shots/mac-elements-2-light-wide.png) | "Markdown elements" middle: tasks, quotes, callout, code, table, rule, image (light, wide) | `-BitScrollFraction 0.4` |
| [mac-elements-3-dark-narrow.png](shots/mac-elements-3-dark-narrow.png) | "Markdown elements" lower: image, caption, math, footnote, the embed (dark, narrow) | `-BitScrollFraction 0.75` |
| [mac-elements-3-dark-wide.png](shots/mac-elements-3-dark-wide.png) | "Markdown elements" lower: image, caption, math, footnote, the embed (dark, wide) | `-BitScrollFraction 0.75` |
| [mac-elements-3-light-narrow.png](shots/mac-elements-3-light-narrow.png) | "Markdown elements" lower: image, caption, math, footnote, the embed (light, narrow) | `-BitScrollFraction 0.75` |
| [mac-elements-3-light-wide.png](shots/mac-elements-3-light-wide.png) | "Markdown elements" lower: image, caption, math, footnote, the embed (light, wide) | `-BitScrollFraction 0.75` |
| [mac-elements-4-dark-wide.png](shots/mac-elements-4-dark-wide.png) | "Markdown elements" end: the embed and the footnote (dark, wide) | `-BitScrollFraction 1` |
| [mac-filters-dark-wide.png](shots/mac-filters-dark-wide.png) | The filter editor popover (stock predicate editor) (dark, wide) | `-BitPage Bookshelf -BitShow filters` |
| [mac-filters-light-wide.png](shots/mac-filters-light-wide.png) | The filter editor popover (stock predicate editor) (light, wide) | `-BitPage Bookshelf -BitShow filters` |
| [mac-properties-dark-narrow.png](shots/mac-properties-dark-narrow.png) | A collection row's page: the properties grid and Unlinked Mentions (dark, narrow) | `-BitPage "The Remains"` |
| [mac-properties-dark-wide.png](shots/mac-properties-dark-wide.png) | A collection row's page: the properties grid and Unlinked Mentions (dark, wide) | `-BitPage "The Remains"` |
| [mac-properties-light-narrow.png](shots/mac-properties-light-narrow.png) | A collection row's page: the properties grid and Unlinked Mentions (light, narrow) | `-BitPage "The Remains"` |
| [mac-properties-light-wide.png](shots/mac-properties-light-wide.png) | A collection row's page: the properties grid and Unlinked Mentions (light, wide) | `-BitPage "The Remains"` |
| [mac-row-template-dark-wide.png](shots/mac-row-template-dark-wide.png) | A collection's row template opened (dark, wide) | `-BitPage Bookshelf -BitShow template` |
| [mac-row-template-light-wide.png](shots/mac-row-template-light-wide.png) | A collection's row template opened (light, wide) | `-BitPage Bookshelf -BitShow template` |
| [mac-saved-search-dark-wide.png](shots/mac-saved-search-dark-wide.png) | A saved search's results page ("Sync notes") (dark, wide) | `-BitPage "Sync notes"` |
| [mac-saved-search-light-wide.png](shots/mac-saved-search-light-wide.png) | A saved search's results page ("Sync notes") (light, wide) | `-BitPage "Sync notes"` |
| [mac-subpages-dark-wide.png](shots/mac-subpages-dark-wide.png) | A page's subpages under its text (parity-1) (dark, wide) | `-BitPage "Why native" -BitShow subpages` |
| [mac-subpages-light-wide.png](shots/mac-subpages-light-wide.png) | A page's subpages under its text (parity-1) (light, wide) | `-BitPage "Why native" -BitShow subpages` |
| [mac-tasks-dark-narrow.png](shots/mac-tasks-dark-narrow.png) | Tasks, grouped (the first row selected) (dark, narrow) | `-BitPage tasks` |
| [mac-tasks-dark-wide.png](shots/mac-tasks-dark-wide.png) | Tasks, grouped (the first row selected) (dark, wide) | `-BitPage tasks` |
| [mac-tasks-light-narrow.png](shots/mac-tasks-light-narrow.png) | Tasks, grouped (the first row selected) (light, narrow) | `-BitPage tasks` |
| [mac-tasks-light-wide.png](shots/mac-tasks-light-wide.png) | Tasks, grouped (the first row selected) (light, wide) | `-BitPage tasks` |
| [mac-today-dark-narrow.png](shots/mac-today-dark-narrow.png) | Today's note (dark, narrow) | `-BitPage today` |
| [mac-today-dark-wide.png](shots/mac-today-dark-wide.png) | Today's note (dark, wide) | `-BitPage today` |
| [mac-today-light-narrow.png](shots/mac-today-light-narrow.png) | Today's note (light, narrow) | `-BitPage today` |
| [mac-today-light-wide.png](shots/mac-today-light-wide.png) | Today's note (light, wide) | `-BitPage today` |
