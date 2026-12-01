# M6 results, iPhone half (m6-b)

Date: 2026-11-30. Branch `m6-b` (from `m6` at 938a611), with m6-a's model commit `0063f4e` merged. iPhone 17 Simulator (iOS 27.3),
Release builds, scratch stores only (`-BitDatabase` in the app's tmp). Read with [plan.md](../archive/plans/m6-plan.md) (M6-1 … M6-9).
m6-a's Mac half (through `3a2f85f`) is merged too (`5493d37`), so `m6-b` merges into `m6` without conflicts; both apps build and
the 63 BitKit tests pass at the head.

## Tally

| Item | Status | Notes |
|---|---|---|
| M6-9 Editable embeds | **Done** | The collection screen's own cells in a `bit-view` block, editing in place; 6 rows, then "N more" |
| M6-1 Named views | **Done** | Tabs scroll past three; New View, Rename, Duplicate, Reorder Views, Delete; blocks pick their view |
| M6-2 Group by | **Done** | Table, list, gallery; headers with name, count, fold (per device), New in the group. Not in blocks (decision 3) |
| M6-3 Filters | **Done** | Inset-grouped sheet: property, condition, value per row; All/Any; relative dates; the toolbar button fills while active |
| M6-4 Row templates | **Done** | Edit Row Template… / Remove Row Template in the collection's ⋯; New uses it (the model's `addRow`) |
| M6-5 Page-link property | **Done** | Table cells and the properties grid; a tap opens the page; Edit Links… is a page search sheet; Add Property offers Page Link |
| M6-6 Tags | **Done** | `#` lists every tag with counts, `#ta` narrows; a tag row searches it; a tap on an inline `#tag` opens that search; Tags options suggest known tags |
| M6-7 Front matter import | **Done** | Library ⋯ ▸ Import Markdown… (Files, several); `.md` pasted or dropped in a page becomes a subpage (decision 6). No share extension exists |
| M6-8 Saved searches | **Done** | Library Searches section; Save Search in the results; live results screen, restored by id; Rename, Edit Query, Pin, Icon & Color, Move to Trash |
| Keyboard shortcuts | **Done (nothing to add)** | The Mac's M6 commands (Filter Rows…, Edit Row Template…, Import Markdown…, Edit Query…) have no key equivalents, so there are no keys to copy; titles match where both apps have the command |

## What landed

**Editable embeds (M6-9).** The collection screen's table header and rows, list rows and gallery tiles moved to
`Apps/iOS/CollectionCells.swift`; the collection screen and the block in a page (`Apps/iOS/CollectionBlockView.swift`) both render
them, with one owner protocol (`CollectionCellOwner`: open, ask, pick a date, pick pages, a field's focus). A block edits in place as
the screen does: text, number and URL fields, checkboxes, select and multi-select menus (New Option…), the date sheet, page links;
a title, a list row or a tile opens the page; a header tap sorts and its menu edits the column (the collection's own view, as on the
screen). Six rows, then "N more", which opens the collection; a calendar block keeps M5-17's list of coming dated rows. Touch and hold a
row: the page preview and the page menu. The block's cells are made once and reconfigured when the collection changes, so typing and
scrolling never rebuild it. A value field resigning makes the text view refuse focus for a turn (M4-1's rule for tables), and the
field scrolls into view above the keyboard. Multi-select pills are cached (two image renders each were the block's largest cost).
[Block, light](screenshots/iphone-embed-light.png) ([dark](screenshots/iphone-embed-dark.png)).

**Named views (M6-1).** The tabs are the views' names in order (stock segmented control); past three they size to their names and
scroll sideways. ⋯ starts with the current view's section: New View ▸ (kind), Rename View…, Duplicate View, Reorder Views… (a stock
list in edit mode, the M5-16 sheet made generic: `ReorderSheet`), Delete View (disabled on the last). A block's title shows the view's
name once views have names; touch and hold the title: Show View ▸ (rewrites `view=`, one undo step "Change View", as the Mac
switcher does), Open, Remove from Page. [The ⋯ menu](screenshots/iphone-collection-menu-light.png), [tabs and a grouped list](screenshots/iphone-views-light.png) ([dark](screenshots/iphone-views-dark.png)).

**Group by (M6-2).** A Group By pull-down next to Sort and Filter (filled while grouped; not on a calendar). Each group is a section
with a header: fold chevron, name, row count, and a + that starts a row with the group's value (`newRowProps(group:)`). Folds are
per device and per view (`CollectionSupport.setFolded`). Table: the header row is pinned to the screen's left edge while the grid
scrolls sideways (`TableGridLayout` now lays out sections, still uniform rows, so the visible range stays a slice). List: inset-grouped
sections with supplementary headers. Gallery: a boundary header per section.
[Table](screenshots/iphone-tablegroups-light.png) ([dark](screenshots/iphone-tablegroups-dark.png)),
[gallery](screenshots/iphone-gallerygroups-light.png) ([dark](screenshots/iphone-gallerygroups-dark.png)).

**Filters (M6-3).** The toolbar's filter button opens a stock inset-grouped sheet (medium and large): Show Pages Matching All Filters /
Any Filter (with two or more), one row per filter with a property pull-down, a condition pull-down (the model's `ops(for:)` and
titles) and the value under them: an option menu (select, multi-select), a field (text, number, URL, Name), a date sheet (is, before,
after), a page picker (page link); relative dates and empty/checked conditions take none. Add Filter ▸ property, swipe to delete,
Clear Filters. Every change saves at once, so the rows behind the sheet follow and Done only closes. A new filter starts with a value
that doesn't hide everything (the first option, today, a checked box, "is not empty" for a page link). The button stays filled while any
filter is on, and the count line reads "3 of 6 pages". [Sheet](screenshots/iphone-filters-light.png) ([dark](screenshots/iphone-filters-dark.png)).

**Row templates (M6-4).** ⋯ ▸ Edit Row Template… (made on first use, opens in the editor like any page) and Remove Row Template
(only when there is one), from `CollectionSupport.templateMenu`. New, the group +, and a calendar day's New Page all go through the
model's `addRow`, which starts from the template.

**Page links (M6-5).** In the table and the properties grid a value shows its pages' current titles in link color. Empty: a tap opens
the page search sheet. With pages: a tap shows a menu with each page (opens it) and Edit Links…. The sheet (`PageLinkSheet`) is a
stock list with a search field: the `[[` suggestions (recent first, fuzzy titles and aliases), the linked pages on top with swipe to
remove, Done to save; as a filter value it picks one page and closes. Add Property lists Page Link (it is in `PropType.allCases`).
[Grid](screenshots/iphone-pagelink-light.png) ([dark](screenshots/iphone-pagelink-dark.png)),
[menu](screenshots/iphone-pagelink-menu-light.png), [sheet](screenshots/iphone-pagelink-sheet-light.png).

**Tags (M6-6).** In the Library's search, `#` alone lists every tag with its page count (`allTags`), `#ta` lists the tags starting so
above the pages; a tag row puts `#tag` in the field. A tap on an inline `#tag` in any page goes back to the Library with that search
(`BitTextViewCallbacks.openTag`). Tags property menus offer every known tag (the model's `CollectionSupport.choices`, used by the
table, blocks and the properties grid). [Tags](screenshots/iphone-tags-light.png) ([dark](screenshots/iphone-tags-dark.png)).

**Front matter import (M6-7).** Library ⋯ ▸ Import Markdown…: the Files picker, several `.md` files, each a top-level page through
the shared `MarkdownImport.run` (m6-a's, so both apps read files the same way; one file opens). A `.md` file pasted or dropped into a page: a paste delegate on the iPhone text view hands the
file to the app, which imports it under the page (decision 6) and puts its link in the text on a line of its own. Checked with
`-BitShow pastemd`: `subpage true, props ["Tags", "booked", "budget", "leaves", "link", "related", "status"], link in text true`.
There is no share extension, so nothing to extend there. [Imported page](screenshots/iphone-import-light.png) ([dark](screenshots/iphone-import-dark.png)).

**Saved searches (M6-8).** A Searches section between Pinned and Recent (name, the query beside it). Save Search is the first row of
the results whenever the field has a query; it asks for a name (the query by default). A saved search opens a results screen: a large
title, "5 pages for “sync”", the live results (`observeSearchResults`), the stock empty state; state restoration stores its page id
(the router opens kind `search` in this screen). Its menu, in the Library, on the screen's ⋯: Rename…, Edit Query…, Pin, Icon &
Color…, Move to Trash (an undo step, as for pages). [Library](screenshots/iphone-searches-light.png) ([dark](screenshots/iphone-searches-dark.png)),
[tags](screenshots/iphone-tags-light.png),
[results](screenshots/iphone-savedsearch-light.png) ([dark](screenshots/iphone-savedsearch-dark.png)).

**Checked on the Simulator** (agent-device and `-BitShow` hooks): a text value typed into a block's table is saved through the shared
commit path and both blocks of the same collection update; the keyboard goes away on Return and the page's text doesn't take focus;
Edit Row Template… opens the template page; the page sheet searches and keeps the linked pages on top; a pasted `.md` file becomes a
subpage with its front matter as properties and its link in the text.

## Benchmarks

Release, iPhone 17 Simulator, interleaved A/B runs against the M6 base build (`f1d7eab`: `m6` plus the bench page) on the same
store, so machine noise hits both. m6-a held `mac-app` (Mac snapshots) during some runs; `bench` was held by one agent at a time.
Raw JSON: bench-iphone/ (removed in the repo cleanup; in git history) (`ab-*` embeds, `m5-*` base collection, `m6-*` this branch).

**A page with two embedded 500-row collections** ("Big embeds": a table block and a gallery block)

| | M6 base | m6-b |
|---|---|---|
| `editoropen`, first editor of the process: viewDidLoad / first frame (3 runs) | 41–60 / 238–338 ms | 36–67 / 253–339 ms |
| `editoropen`, second editor: first frame | 136–163 ms | 159–162 ms |
| `pagescroll` (24 pt steps, 3 sweeps): step work p50 / p95 / max | 2.9–3.0 / 6.4–12.8 / 15.8–20.7 ms | 1.7–1.9 / 10.8–10.9 / 21.2–28.4 ms |
| `pagescroll`: dropped steps | 1–2 of 30 | 2 of 36 |

The block now holds the table's real controls (seven rows of buttons and fields) instead of six plain buttons: about 15–25 ms more on
the first open of such a page, most of it making the controls (`UITextField`s, button configurations), within run-to-run noise on the
first editor and ~20 ms on the second. The page is taller (855 vs 737 pt), so the sweep has more steps; per-step work is lower at the
median, the worst step is the first one, as before. Nothing is rebuilt while typing or scrolling.

**500-row collection** (`-BitSeedCollection 500 -BitBench collection -BitCollectionKind … [-BitCollectionGroup Status]`), open to appeared:

| | M6 base | m6-b, not grouped | m6-b, grouped by Status |
|---|---|---|---|
| Table | 358 / 375 ms | 315 / 230 ms | 282 / 230 ms |
| List | 197 / 172 ms | 168 / 139 ms | 180 / 155 ms |
| Gallery | 195 / 165 ms | 146 / 149 ms | 142 / 158 ms |
| Text-height relayout (table / list / gallery) | 1.7–1.9 / 4.4–6.4 / 1.3–1.4 ms | 1.7–1.8 / 4.6–4.9 / 1.2–1.3 ms | 1.8–2.4 / 5.3–5.7 / 1.3–1.8 ms |

No regression from M6 (named views, grouping, the shared cells), and grouping costs nothing measurable (the grouped table is one more
pass over the rows; the list and gallery get a header per group). The M5 report's "~80 / ~110 / ~90 ms" was measured launched straight
into the collection; on this bench, with this machine today, the same code measures as the base column above (the design pass saw
223–394 / 155–170 / 149–169 ms on it).

## Proposed decisions (for PLAN §15g)

1. **A block in a page is the collection screen's cells, capped at six rows.** Same controls, same editing; a header tap sorts the
   collection's view (the block has no view of its own).
2. **A block's view is chosen from its title's menu** (Show View ▸), which rewrites `view=` like the Mac switcher; the view's name
   shows after the collection's once its views have names.
3. **Blocks don't show groups.** Six rows split into headers read badly in a page; grouping stays on the collection screen (and the
   block's rows keep the view's sort and filters).
4. **Folded groups are per device and per view**; folding is a tap on the header, New is the header's +.
5. **The filter sheet saves every change at once** (no Cancel): the rows behind it follow; a new filter starts with a value that
   doesn't empty the view.
6. **A `.md` file pasted or dropped into a page becomes a subpage** of that page (a row when it's a collection's text, top level from
   a daily note) and its link goes in the text where it was dropped.
7. **Save Search lives in the search results** as their first row (a button in a toolbar-integrated search field has no room).
8. **A saved search's menu** is the page menu cut to what fits a search: Rename, Edit Query, Pin, Icon & Color, Move to Trash.
9. **A tap on an inline `#tag` opens the search**, like a tap on a link opens its page (to edit a tag, tap beside it).

## Changes outside `Apps/iOS`

- `BitTextView+iOS.swift` (iPhone-only): the embed protocol gains field focus, reveal, change view and remove; embeds take taps like
  tables; a paste delegate for `.md` files.
- `EditorEngine.swift`, `EditorCallbacks.swift`, `BitTextView+Shared.swift`: both halves added `Target.tag` and `callbacks.openTag`
  the same way; the merge kept m6-a's text, the iPhone only uses it (and taps a tag only when `openTag` is set).
- `Apps/Shared/Completion.swift`: `[[` leaves saved searches out (one condition).
- `Apps/Shared/AppServices.swift`: `-BitSeedCollection` also makes "Big embeds", a page with two blocks of the big collection.
- `Apps/Shared/LaunchOptions.swift`: `-BitCollectionGroup <property>` for the collection bench; `tools/README.md` lists the new flags.
- No BitKit change: the model's API fit.

## Risks

- **Two markdown drop paths on iPhone.** The paste delegate (`BitTextView.importMarkdownFile`, iPhone-only) predates m6-a's shared
  `callbacks.importMarkdownFiles` (Mac). Both end in `MarkdownImport.run`; folding the iPhone onto the shared callback is a small
  follow-up (it takes URLs, the paste delegate has item providers).
- **Drops were not driven on the Simulator** (agent-device has no drag); the paste path, which drops share through the paste delegate,
  was checked with `-BitShow pastemd`.
- **A tap on a `#tag` always opens the search**, as a tap on a link does; editing a tag means tapping beside it (decision 9).
- **Block controls on first open** cost ~15–25 ms on a page with a big table block (above). If it shows on the phone, the next step is
  making the table cell's text fields lazily (a label until tapped), which would also help the collection screen.
- **Folded groups are keyed by group id** (`o:<option>`): renaming an option unfolds its group on this device.
- **The filter sheet shows Name first** among properties (filters on the title, as the model allows); the Mac's predicate editor may
  order differently.
- **No iPad / landscape check** of the scrolling tabs beyond the portrait iPhone.
