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
| [ios-collection-list-dark.png](shots/ios-collection-list-dark.png) | The Bookshelf as a list ("Unread or owned") (dark) | `-BitCollectionKind list` |
| [ios-collection-list-light.png](shots/ios-collection-list-light.png) | The Bookshelf as a list ("Unread or owned") (light) | `-BitCollectionKind list` |
| [ios-collection-menu-dark.png](shots/ios-collection-menu-dark.png) | The collection page's ⋯ menu (dark) | tap ⋯ |
| [ios-collection-menu-light.png](shots/ios-collection-menu-light.png) | The collection page's ⋯ menu (light) | tap ⋯ |
| [ios-collection-table-dark.png](shots/ios-collection-table-dark.png) | The Bookshelf as a table, grouped by Status ("By status") (dark) | `-BitPage Bookshelf -BitCollectionKind table` |
| [ios-collection-table-light.png](shots/ios-collection-table-light.png) | The Bookshelf as a table, grouped by Status ("By status") (light) | `-BitPage Bookshelf -BitCollectionKind table` |
| [ios-completion-dark.png](shots/ios-completion-dark.png) | The page-link completion bar for `[[Kyo` above the keyboard (dark) | tap in text, type ` [[Kyo` |
| [ios-completion-light.png](shots/ios-completion-light.png) | The page-link completion bar for `[[Kyo` above the keyboard (light) | tap in text, type ` [[Kyo` |
| [ios-elements-1-dark.png](shots/ios-elements-1-dark.png) | "Markdown elements" top: title, Latin, Korean and mixed paragraphs, headings 1 to 6 (dark) | `-BitPage "Markdown elements"` (`-BitSeedElements YES`) |
| [ios-elements-1-light.png](shots/ios-elements-1-light.png) | "Markdown elements" top: title, Latin, Korean and mixed paragraphs, headings 1 to 6 (light) | `-BitPage "Markdown elements"` (`-BitSeedElements YES`) |
| [ios-elements-2-dark.png](shots/ios-elements-2-dark.png) | Inline styles (bold, italic, strike, highlight, code, web link, page link, tag, dates), lists, nesting, tasks (dark) | scrolled |
| [ios-elements-2-light.png](shots/ios-elements-2-light.png) | Inline styles (bold, italic, strike, highlight, code, web link, page link, tag, dates), lists, nesting, tasks (light) | scrolled |
| [ios-elements-3-dark.png](shots/ios-elements-3-dark.png) | Tasks, quotes (one line, multi-line, nested), callout, code block, table, rule, image (dark) | scrolled |
| [ios-elements-3-light.png](shots/ios-elements-3-light.png) | Tasks, quotes (one line, multi-line, nested), callout, code block, table, rule, image (light) | scrolled |
| [ios-elements-4-dark.png](shots/ios-elements-4-dark.png) | Image with caption, inline and display math, footnote reference, the Bookshelf embed (dark) | scrolled |
| [ios-elements-4-light.png](shots/ios-elements-4-light.png) | Image with caption, inline and display math, footnote reference, the Bookshelf embed (light) | scrolled |
| [ios-elements-5-dark.png](shots/ios-elements-5-dark.png) | The embed, the footnote, the end (dark) | scrolled to the end |
| [ios-elements-5-light.png](shots/ios-elements-5-light.png) | The embed, the footnote, the end (light) | scrolled to the end |
| [ios-elements-revealed-heading5-dark.png](shots/ios-elements-revealed-heading5-dark.png) | Heading 5 with the caret on it (`#####` revealed) (dark) | tap the heading |
| [ios-elements-revealed-heading5-light.png](shots/ios-elements-revealed-heading5-light.png) | Heading 5 with the caret on it (`#####` revealed) (light) | tap the heading |
| [ios-elements-revealed-inline-dark.png](shots/ios-elements-revealed-inline-dark.png) | The inline-styles line with the caret on it (markers near the caret revealed), formatting bar (dark) | tap the line |
| [ios-elements-revealed-inline-light.png](shots/ios-elements-revealed-inline-light.png) | The inline-styles line with the caret on it (markers near the caret revealed), formatting bar (light) | tap the line |
| [ios-elements-revealed-rule-light.png](shots/ios-elements-revealed-rule-light.png) | The rule with the caret on it (`---` revealed), image placeholder below (light) | tap the rule |
| [ios-filters-dark.png](shots/ios-filters-dark.png) | The filter sheet (no filters yet) (dark) | `-BitShow filters` |
| [ios-filters-light.png](shots/ios-filters-light.png) | The filter sheet (no filters yet) (light) | `-BitShow filters` |
| [ios-image-loading-dark.png](shots/ios-image-loading-dark.png) | An image's loading placeholder in "Markdown elements" (dark) | `-BitDelayImages 20`, scrolled |
| [ios-image-loading-light.png](shots/ios-image-loading-light.png) | An image's loading placeholder in "Markdown elements" (light) | `-BitDelayImages 20`, scrolled |
| [ios-image-selected-dark.png](shots/ios-image-selected-dark.png) | An image selected (blue frame, Open and Edit Caption) (dark) | tap the image |
| [ios-image-viewer-dark.png](shots/ios-image-viewer-dark.png) | The image viewer (Quick Look) on "Photos" (dark) | `-BitShow viewer` |
| [ios-image-viewer-light.png](shots/ios-image-viewer-light.png) | The image viewer (Quick Look) on "Photos" (light) | `-BitShow viewer` |
| [ios-journal-calendar-dark.png](shots/ios-journal-calendar-dark.png) | The journal's Go to Date calendar (dark) | tap the calendar button |
| [ios-journal-calendar-light.png](shots/ios-journal-calendar-light.png) | The journal's Go to Date calendar (light) | tap the calendar button |
| [ios-journal-dark.png](shots/ios-journal-dark.png) | The journal, days with notes and tasks (dark) | `-BitShow journal` |
| [ios-journal-empty-dark.png](shots/ios-journal-empty-dark.png) | The journal on an empty store: today, blank (dark) | fresh store |
| [ios-journal-empty-light.png](shots/ios-journal-empty-light.png) | The journal on an empty store: today, blank (light) | fresh store |
| [ios-journal-light.png](shots/ios-journal-light.png) | The journal, days with notes and tasks (light) | `-BitShow journal` |
| [ios-library-dark.png](shots/ios-library-dark.png) | The Library: Today (with the tasks-left ring), Tasks, Journal, Pinned, Searches (dark) | `-BitSeed -BitSeedM6 -BitSeedM7 -BitSeedElements -BitSeedJournal 20` store, launched |
| [ios-library-empty-dark.png](shots/ios-library-empty-dark.png) | The Library on an empty store: Today, Tasks, Journal and a bare "Pages" header (dark) | fresh store, no seed |
| [ios-library-empty-light.png](shots/ios-library-empty-light.png) | The Library on an empty store: Today, Tasks, Journal and a bare "Pages" header (light) | fresh store, no seed |
| [ios-library-light.png](shots/ios-library-light.png) | The Library: Today (with the tasks-left ring), Tasks, Journal, Pinned, Searches (light) | `-BitSeed -BitSeedM6 -BitSeedM7 -BitSeedElements -BitSeedJournal 20` store, launched |
| [ios-library-menu-dark.png](shots/ios-library-menu-dark.png) | The Library's ⋯ (Daily Template, Trash, Import, Export All, Open to, Settings) (dark) | tap ⋯ |
| [ios-library-menu-light.png](shots/ios-library-menu-light.png) | The Library's ⋯ (Daily Template, Trash, Import, Export All, Open to, Settings) (light) | tap ⋯ |
| [ios-library-row-menu-dark.png](shots/ios-library-row-menu-dark.png) | A Library row's context menu (Projects): its preview and the page menu (dark) | touch and hold the row |
| [ios-library-row-menu-light.png](shots/ios-library-row-menu-light.png) | A Library row's context menu (Projects): its preview and the page menu (light) | touch and hold the row |
| [ios-link-preview-dark.png](shots/ios-link-preview-dark.png) | A page link's preview (touch and hold): the page's start and Open, Copy Page Link (dark) | touch and hold a link |
| [ios-link-preview-light.png](shots/ios-link-preview-light.png) | A page link's preview (touch and hold): the page's start and Open, Copy Page Link (light) | touch and hold a link |
| [ios-page-dark.png](shots/ios-page-dark.png) | A page in the editor ("On writing slowly") (dark) | `-BitPage sample` |
| [ios-page-light.png](shots/ios-page-light.png) | A page in the editor ("On writing slowly") (light) | `-BitPage sample` |
| [ios-page-menu-dark.png](shots/ios-page-menu-dark.png) | The editor's ⋯ menu (before the fix in this branch: Revert To and Move to Trash scrolled out of sight) (dark) | tap ⋯ |
| [ios-page-menu-light.png](shots/ios-page-menu-light.png) | The editor's ⋯ menu (before the fix in this branch: Revert To and Move to Trash scrolled out of sight) (light) | tap ⋯ |
| [ios-properties-dark.png](shots/ios-properties-dark.png) | A collection row's page: the properties grid and Unlinked Mentions (dark) | `-BitPage "The Remains"` |
| [ios-properties-light.png](shots/ios-properties-light.png) | A collection row's page: the properties grid and Unlinked Mentions (light) | `-BitPage "The Remains"` |
| [ios-revisions-dark.png](shots/ios-revisions-dark.png) | Revert To: the diff sheet against an older version (dark) | `-BitShow revert` |
| [ios-revisions-light.png](shots/ios-revisions-light.png) | Revert To: the diff sheet against an older version (light) | `-BitShow revert` |
| [ios-search-dark.png](shots/ios-search-dark.png) | The Library search for "sync": Save Search, then results with snippets (dark) | `-BitShow search -BitQuery sync` |
| [ios-search-empty-dark.png](shots/ios-search-empty-dark.png) | The search with no results ("zzqx") (dark) | `-BitShow search -BitQuery zzqx` |
| [ios-search-empty-light.png](shots/ios-search-empty-light.png) | The search with no results ("zzqx") (light) | `-BitShow search -BitQuery zzqx` |
| [ios-search-light.png](shots/ios-search-light.png) | The Library search for "sync": Save Search, then results with snippets (light) | `-BitShow search -BitQuery sync` |
| [ios-settings-2-dark.png](shots/ios-settings-2-dark.png) | Settings at the large detent (Pages, Journal, Sync) (dark) | swipe the sheet up |
| [ios-settings-2-light.png](shots/ios-settings-2-light.png) | Settings at the large detent (Pages, Journal, Sync) (light) | swipe the sheet up |
| [ios-settings-dark.png](shots/ios-settings-dark.png) | Settings at its medium detent (dark) | ⋯ ▸ Settings |
| [ios-settings-light.png](shots/ios-settings-light.png) | Settings at its medium detent (light) | ⋯ ▸ Settings |
| [ios-share-dark.png](shots/ios-share-dark.png) | The share sheet for a page (Share… in ⋯) (dark) | ⋯ ▸ Share… |
| [ios-share-light.png](shots/ios-share-light.png) | The share sheet for a page (Share… in ⋯) (light) | ⋯ ▸ Share… |
| [ios-table-cell-edit-light.png](shots/ios-table-cell-edit-light.png) | A table cell being edited in place (the table moves about 20 pt right while it is open) (light) | tap a cell in "Markdown elements" |
| [ios-table-editor-dark.png](shots/ios-table-editor-dark.png) | The table sheet (tap a table) (dark) | tap the table in "Markdown elements" |
| [ios-tasks-dark.png](shots/ios-tasks-dark.png) | Tasks, grouped Overdue / Today / Upcoming (dark) | `-BitShow tasks` |
| [ios-tasks-empty-dark.png](shots/ios-tasks-empty-dark.png) | Tasks on an empty store (dark) | fresh store, `-BitShow tasks` |
| [ios-tasks-empty-light.png](shots/ios-tasks-empty-light.png) | Tasks on an empty store (light) | fresh store, `-BitShow tasks` |
| [ios-tasks-light.png](shots/ios-tasks-light.png) | Tasks, grouped Overdue / Today / Upcoming (light) | `-BitShow tasks` |
| [ios-tasks-menu-dark.png](shots/ios-tasks-menu-dark.png) | A task's context menu (Open, Mark as Done, Reschedule) (dark) | touch and hold a task |
| [ios-tasks-menu-light.png](shots/ios-tasks-menu-light.png) | A task's context menu (Open, Mark as Done, Reschedule) (light) | touch and hold a task |
| [ios-tasks-reschedule-dark.png](shots/ios-tasks-reschedule-dark.png) | Reschedule open in the task's menu: Today, Tomorrow, Next Week, Pick Date… (dark) | then tap Reschedule |
| [ios-tasks-reschedule-light.png](shots/ios-tasks-reschedule-light.png) | Reschedule open in the task's menu: Today, Tomorrow, Next Week, Pick Date… (light) | then tap Reschedule |
| [ios-today-dark.png](shots/ios-today-dark.png) | Today's note with the Due today list and the day bar (dark) | `-BitPage today` |
| [ios-today-light.png](shots/ios-today-light.png) | Today's note with the Due today list and the day bar (light) | `-BitPage today` |
| [ios-trash-empty-dark.png](shots/ios-trash-empty-dark.png) | Trash, empty (dark) | ⋯ ▸ Trash |
| [ios-trash-empty-light.png](shots/ios-trash-empty-light.png) | Trash, empty (light) | ⋯ ▸ Trash |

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
| [mac-completion-dark-wide.png](shots/mac-completion-dark-wide.png) | Page-link completion for `[[wr` (dark, wide) | `-BitShow completion` |
| [mac-completion-light-wide.png](shots/mac-completion-light-wide.png) | Page-link completion for `[[wr` (light, wide) | `-BitShow completion` |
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
| [mac-elements-4-dark-narrow.png](shots/mac-elements-4-dark-narrow.png) | "Markdown elements" end: the embed and the footnote (dark, narrow) | `-BitScrollFraction 1` |
| [mac-elements-4-dark-wide.png](shots/mac-elements-4-dark-wide.png) | "Markdown elements" end: the embed and the footnote (dark, wide) | `-BitScrollFraction 1` |
| [mac-elements-4-light-narrow.png](shots/mac-elements-4-light-narrow.png) | "Markdown elements" end: the embed and the footnote (light, narrow) | `-BitScrollFraction 1` |
| [mac-elements-4-light-wide.png](shots/mac-elements-4-light-wide.png) | "Markdown elements" end: the embed and the footnote (light, wide) | `-BitScrollFraction 1` |
| [mac-elements-revealed-callout-dark-wide.png](shots/mac-elements-revealed-callout-dark-wide.png) | The callout's first line with the caret on it (dark, wide) | `-BitCaretAfter "A callout"` |
| [mac-elements-revealed-callout-light-wide.png](shots/mac-elements-revealed-callout-light-wide.png) | The callout's first line with the caret on it (light, wide) | `-BitCaretAfter "A callout"` |
| [mac-elements-revealed-code-dark-wide.png](shots/mac-elements-revealed-code-dark-wide.png) | The code block with the caret in it (dark, wide) | `-BitCaretAfter "print(greeting"` |
| [mac-elements-revealed-code-light-wide.png](shots/mac-elements-revealed-code-light-wide.png) | The code block with the caret in it (light, wide) | `-BitCaretAfter "print(greeting"` |
| [mac-elements-revealed-date-dark-wide.png](shots/mac-elements-revealed-date-dark-wide.png) | The task line with its date chip, caret after the date (dark, wide) | `-BitCaretAfter "An open task @"` |
| [mac-elements-revealed-date-light-wide.png](shots/mac-elements-revealed-date-light-wide.png) | The task line with its date chip, caret after the date (light, wide) | `-BitCaretAfter "An open task @"` |
| [mac-elements-revealed-heading-dark-wide.png](shots/mac-elements-revealed-heading-dark-wide.png) | Heading 2 with the caret on it (dark, wide) | `-BitCaretAfter "Heading 2"` |
| [mac-elements-revealed-heading-light-wide.png](shots/mac-elements-revealed-heading-light-wide.png) | Heading 2 with the caret on it (light, wide) | `-BitCaretAfter "Heading 2"` |
| [mac-elements-revealed-inline-dark-wide.png](shots/mac-elements-revealed-inline-dark-wide.png) | The inline-styles line with the caret on it (dark, wide) | `-BitCaretAfter "Inline: "` |
| [mac-elements-revealed-inline-light-wide.png](shots/mac-elements-revealed-inline-light-wide.png) | The inline-styles line with the caret on it (light, wide) | `-BitCaretAfter "Inline: "` |
| [mac-elements-revealed-math-dark-wide.png](shots/mac-elements-revealed-math-dark-wide.png) | Display math with the caret in it (dark, wide) | `-BitCaretAfter "dx = "` |
| [mac-elements-revealed-math-light-wide.png](shots/mac-elements-revealed-math-light-wide.png) | Display math with the caret in it (light, wide) | `-BitCaretAfter "dx = "` |
| [mac-elements-revealed-quote-dark-wide.png](shots/mac-elements-revealed-quote-dark-wide.png) | The nested quote line with the caret on it (dark, wide) | `-BitCaretAfter "with a nested"` |
| [mac-elements-revealed-quote-light-wide.png](shots/mac-elements-revealed-quote-light-wide.png) | The nested quote line with the caret on it (light, wide) | `-BitCaretAfter "with a nested"` |
| [mac-elements-revealed-table-dark-wide.png](shots/mac-elements-revealed-table-dark-wide.png) | The table with the caret in a cell (dark, wide) | `-BitCaretAfter "Kazuo Ishiguro |"` |
| [mac-elements-revealed-table-light-wide.png](shots/mac-elements-revealed-table-light-wide.png) | The table with the caret in a cell (light, wide) | `-BitCaretAfter "Kazuo Ishiguro |"` |
| [mac-empty-journal-dark-wide.png](shots/mac-empty-journal-dark-wide.png) | An empty vault: the journal (dark, wide) | fresh store, `-BitPage journal` |
| [mac-empty-journal-light-wide.png](shots/mac-empty-journal-light-wide.png) | An empty vault: the journal (light, wide) | fresh store, `-BitPage journal` |
| [mac-empty-tasks-dark-wide.png](shots/mac-empty-tasks-dark-wide.png) | An empty vault: Tasks' empty state with New Task (dark, wide) | fresh store, `-BitPage tasks` |
| [mac-empty-tasks-light-wide.png](shots/mac-empty-tasks-light-wide.png) | An empty vault: Tasks' empty state with New Task (light, wide) | fresh store, `-BitPage tasks` |
| [mac-empty-today-dark-wide.png](shots/mac-empty-today-dark-wide.png) | An empty vault: today's blank note (dark, wide) | fresh store |
| [mac-empty-today-light-wide.png](shots/mac-empty-today-light-wide.png) | An empty vault: today's blank note (light, wide) | fresh store |
| [mac-filters-dark-wide.png](shots/mac-filters-dark-wide.png) | The filter editor popover (stock predicate editor) (dark, wide) | `-BitPage Bookshelf -BitShow filters` |
| [mac-filters-light-wide.png](shots/mac-filters-light-wide.png) | The filter editor popover (stock predicate editor) (light, wide) | `-BitPage Bookshelf -BitShow filters` |
| [mac-findbar-dark-wide.png](shots/mac-findbar-dark-wide.png) | The find bar (dark, wide) | `-BitShow findbar` |
| [mac-findbar-light-wide.png](shots/mac-findbar-light-wide.png) | The find bar (light, wide) | `-BitShow findbar` |
| [mac-icon-picker-dark-wide.png](shots/mac-icon-picker-dark-wide.png) | Icon & Color popover (dark, wide) | `-BitShow icon` |
| [mac-icon-picker-light-wide.png](shots/mac-icon-picker-light-wide.png) | Icon & Color popover (light, wide) | `-BitShow icon` |
| [mac-image-menu-dark-wide.png](shots/mac-image-menu-dark-wide.png) | An image's menu (Quick Look, Edit Caption, Size) (dark, wide) | `-BitPage "Kyoto in November" -BitShow imagemenu` |
| [mac-image-menu-light-wide.png](shots/mac-image-menu-light-wide.png) | An image's menu (Quick Look, Edit Caption, Size) (light, wide) | `-BitPage "Kyoto in November" -BitShow imagemenu` |
| [mac-journal-dark-narrow.png](shots/mac-journal-dark-narrow.png) | The journal (dark, narrow) | `-BitPage journal` |
| [mac-journal-dark-wide.png](shots/mac-journal-dark-wide.png) | The journal (dark, wide) | `-BitPage journal` |
| [mac-journal-light-narrow.png](shots/mac-journal-light-narrow.png) | The journal (light, narrow) | `-BitPage journal` |
| [mac-journal-light-wide.png](shots/mac-journal-light-wide.png) | The journal (light, wide) | `-BitPage journal` |
| [mac-link-preview-dark-wide.png](shots/mac-link-preview-dark-wide.png) | A heading link's hover preview ("Packing list › Shoes") (dark, wide) | `-BitPage "Kyoto in November" -BitShow linkpreview` |
| [mac-link-preview-light-wide.png](shots/mac-link-preview-light-wide.png) | A heading link's hover preview ("Packing list › Shoes") (light, wide) | `-BitPage "Kyoto in November" -BitShow linkpreview` |
| [mac-page-dark-narrow.png](shots/mac-page-dark-narrow.png) | A page in the editor ("On writing slowly") with the sidebar (dark, narrow) | `-BitPage sample` |
| [mac-page-dark-wide.png](shots/mac-page-dark-wide.png) | A page in the editor ("On writing slowly") with the sidebar (dark, wide) | `-BitPage sample` |
| [mac-page-light-narrow.png](shots/mac-page-light-narrow.png) | A page in the editor ("On writing slowly") with the sidebar (light, narrow) | `-BitPage sample` |
| [mac-page-light-wide.png](shots/mac-page-light-wide.png) | A page in the editor ("On writing slowly") with the sidebar (light, wide) | `-BitPage sample` |
| [mac-print-dark-wide.png](shots/mac-print-dark-wide.png) | Print or Export: the template sheet with its preview (dark, wide) | `-BitShow print` |
| [mac-print-light-wide.png](shots/mac-print-light-wide.png) | Print or Export: the template sheet with its preview (light, wide) | `-BitShow print` |
| [mac-properties-dark-narrow.png](shots/mac-properties-dark-narrow.png) | A collection row's page: the properties grid and Unlinked Mentions (dark, narrow) | `-BitPage "The Remains"` |
| [mac-properties-dark-wide.png](shots/mac-properties-dark-wide.png) | A collection row's page: the properties grid and Unlinked Mentions (dark, wide) | `-BitPage "The Remains"` |
| [mac-properties-light-narrow.png](shots/mac-properties-light-narrow.png) | A collection row's page: the properties grid and Unlinked Mentions (light, narrow) | `-BitPage "The Remains"` |
| [mac-properties-light-wide.png](shots/mac-properties-light-wide.png) | A collection row's page: the properties grid and Unlinked Mentions (light, wide) | `-BitPage "The Remains"` |
| [mac-quickopen-dark-wide.png](shots/mac-quickopen-dark-wide.png) | Open Quickly, empty query (recents) (dark, wide) | `-BitShow quickopen` |
| [mac-quickopen-light-wide.png](shots/mac-quickopen-light-wide.png) | Open Quickly, empty query (recents) (light, wide) | `-BitShow quickopen` |
| [mac-quickopen-query-dark-wide.png](shots/mac-quickopen-query-dark-wide.png) | Open Quickly for "wr" (dark, wide) | `-BitShow quickopen -BitQuery wr` |
| [mac-quickopen-query-light-wide.png](shots/mac-quickopen-query-light-wide.png) | Open Quickly for "wr" (light, wide) | `-BitShow quickopen -BitQuery wr` |
| [mac-quickopen-tags-dark-wide.png](shots/mac-quickopen-tags-dark-wide.png) | Open Quickly for "#" (tags with counts) (dark, wide) | `-BitShow quickopen -BitQuery "#"` |
| [mac-quickopen-tags-light-wide.png](shots/mac-quickopen-tags-light-wide.png) | Open Quickly for "#" (tags with counts) (light, wide) | `-BitShow quickopen -BitQuery "#"` |
| [mac-revisions-dark-wide.png](shots/mac-revisions-dark-wide.png) | Revert To: the diff sheet (dark, wide) | `-BitPage "Kyoto in November" -BitShow revisiondiff` |
| [mac-revisions-light-wide.png](shots/mac-revisions-light-wide.png) | Revert To: the diff sheet (light, wide) | `-BitPage "Kyoto in November" -BitShow revisiondiff` |
| [mac-row-template-dark-wide.png](shots/mac-row-template-dark-wide.png) | A collection's row template opened (dark, wide) | `-BitPage Bookshelf -BitShow template` |
| [mac-row-template-light-wide.png](shots/mac-row-template-light-wide.png) | A collection's row template opened (light, wide) | `-BitPage Bookshelf -BitShow template` |
| [mac-saved-search-dark-wide.png](shots/mac-saved-search-dark-wide.png) | A saved search's results page ("Sync notes") (dark, wide) | `-BitPage "Sync notes"` |
| [mac-saved-search-light-wide.png](shots/mac-saved-search-light-wide.png) | A saved search's results page ("Sync notes") (light, wide) | `-BitPage "Sync notes"` |
| [mac-settings-general-dark.png](shots/mac-settings-general-dark.png) | Settings ▸ General (dark) | `-BitShow settings:general` |
| [mac-settings-general-light.png](shots/mac-settings-general-light.png) | Settings ▸ General (light) | `-BitShow settings:general` |
| [mac-settings-journal-dark.png](shots/mac-settings-journal-dark.png) | Settings ▸ Journal (dark) | `-BitShow settings:journal` |
| [mac-settings-journal-light.png](shots/mac-settings-journal-light.png) | Settings ▸ Journal (light) | `-BitShow settings:journal` |
| [mac-settings-sync-dark.png](shots/mac-settings-sync-dark.png) | Settings ▸ Sync (not signed in) (dark) | `-BitShow settings:sync` |
| [mac-settings-sync-light.png](shots/mac-settings-sync-light.png) | Settings ▸ Sync (not signed in) (light) | `-BitShow settings:sync` |
| [mac-split-dark-wide.png](shots/mac-split-dark-wide.png) | Split view (two panes) (dark, wide) | `-BitShow split` |
| [mac-split-light-wide.png](shots/mac-split-light-wide.png) | Split view (two panes) (light, wide) | `-BitShow split` |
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
| [mac-trash-dark-wide.png](shots/mac-trash-dark-wide.png) | The Trash window over the main window (dark, wide) | `-BitShow trash` (trashes two sample pages) |
| [mac-trash-light-wide.png](shots/mac-trash-light-wide.png) | The Trash window over the main window (light, wide) | `-BitShow trash` (trashes two sample pages) |
