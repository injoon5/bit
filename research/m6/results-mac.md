# M6 results: the model, the server whitelist and the Mac UI (agent m6-a)

Branch `m6-a`, from `m6` (938a611). The model commit the iPhone agent merges is **0063f4e**
("BitKit: M6 model …"). BitKit's public API has not changed since that commit except for additions (`Store.seedM6()`).
63 BitKit tests pass (9 new; each fails when its fix is reverted, checked one by one). Both apps build at every commit.
The Worker is **not deployed**.

## Tally

| Item | Model | Mac UI | Notes |
|---|---|---|---|
| M6-1 Named views | done | done | Switcher: one segment per view (kind symbol + name), as many as fit. The rest go in the views menu (chevron), which also has New View ▸ kind, Rename View…, Duplicate View, Delete View (never the last), Move View Left/Right. Also under View ▸ Collection View. `bit-view` blocks: the switcher writes the view's id into `view=` |
| M6-2 Group by | done | done | Group pull-down (Status, Tags …; checkbox columns too). Headers in the table (group rows), list and gallery (section headers): disclosure, name, count, +. Folds are per device and per view; + starts the row with the group's value. Also under View ▸ Group By |
| M6-3 Filters | done | done | A stock `NSPredicateEditor` in a popover: All/Any compound row, one row template per property and value kind, so the merged popups offer exactly the ops for each type. Saves as you edit. Clear Filters. The Filter button reads "2 Filters" in the accent color when filters are on. Also View ▸ Filter Rows… |
| M6-4 Row templates | done | done | Edit Row Template… / Remove Row Template in the bar's menu and Format menu. New, a group's +, and a calendar day all start from the template |
| M6-5 Page links | done | done | A token field of pages in table cells and the properties grid. Completion by title (fuzzy, like `[[`); a token's menu has Open. Backlinks say "<Property> property" |
| M6-6 Tags | done | done | `#` in Open Quickly lists every tag with its page count, and picking one searches it. A click on an inline `#tag` opens Open Quickly on it. Tags options and completions suggest every known tag |
| M6-7 Front matter import | done | done | Sidebar drops, editor drops and pastes, and File ▸ Import Markdown… (several files; into the open collection as rows, else the top level) |
| M6-8 Saved searches | done | done | Searches section between Pinned and Pages. Results are a place in the window (stock table: Name, Location, Text), live, with back/forward and restoration. Save Search is the last row of Open Quickly, or ⌘S there. The sidebar menu has Rename…, Edit Query…, Pin, Move to Trash, and File ▸ Edit Query… does the same |
| Server gating | done | n/a | See "Sync and the server" |
| M6-9 iPhone embeds | n/a | n/a | m6-b |

## What landed

**Model (BitKit, 0063f4e).** `CollectionView` gets `name`, `match` and `group` (new file `CollectionViews.swift`; filters decode
per element). `CollectionViews` handles add, duplicate, rename, delete and move. `CollectionQuery.groups`. Filter ops per type,
with `Op.title(for:)` and `Filter.ops(for:)`. `CollectionQuery.Day` gives today and the week start. Overdue reuses
`Store.isDone`/`canMarkDone`. Snapshots carry `today` and `hasTemplate`, and `observeCollection` is day-aware.
Row templates: `PageID.rowTemplate`, `makeRowTemplate`, `removeRowTemplate`, and `addRow` starts from the template.
`PropType.page`, `PageRef`, and `PropValue.display(titles:)`. The link index takes links from properties (negative lines, the
property's name as context) and tags (kind `tag`, inline and Tags property). `PageTags`, `allTags`, `tagSuggestions`, and
`#tag` in `search`. `FrontMatter` and `Store.importMarkdown`. Kind `search` with the synced field `query` (schema v8, which
also reindexes links), `createSearch`/`setQuery`/`observeSearches`/`observeSearchResults`, and `backlinks(_:)`.
Templates and saved searches stay out of rows, the tree, search, Tasks (including dated rows) and exports.

**Shared (`CollectionSupport`, `Apps/Shared`).** View, group, fold, template and tag-choice helpers, `describe(filter)`,
`rows(snap, view:)` (uses Settings ▸ Journal's week start) and `openPage`. `MarkdownImport` (types, run).
`BitTextViewCallbacks.openTag` and `.importMarkdownFiles`, and `EditorEngine.Target.tag`, so the iPhone can wire tag taps the
same way. `-BitSeedM6`.

**Mac.** `CollectionPane+Mac.swift` (switcher, views menu, group headers, sections), `FilterEditor+Mac.swift`
(new), `ValueCell+Mac.swift` (page tokens), `SearchResultsViewController.swift` (new), sidebar, Open Quickly, menus, footer,
and editor drops.

## Screenshots (in-app, `-BitSnapshot`, light and dark)

`screenshots/mac-group-table-*`, `mac-filtered-list-*` (the "Unread or owned" list, Any of two), `mac-group-gallery-*`
(grouped by Tags), `mac-filters-*`, `mac-saved-search-*`, `mac-tags-quickopen-*` (with `-popover.png`: the tag list),
`mac-page-link-*` (the Author page token), `mac-backlinks-*` ("Author page property"), `mac-row-template-*`.

The in-app snapshot (a PDF of the view tree) leaves out segmented controls, push buttons and popups. The switcher, New and
the predicate editor's rows don't show in these images, so their checks are logs instead:

- `-BitShow collectionbar`: segments `By status | Unread or owned | Shelf`, with Finished this year and Calendar in the
  views menu; items `[To read 2] row row [Reading 1] row [Done 3] row row row`.
- `-BitShow "filters:Unread or owned"`: rows `Any of the following are true` / `Status is not Done` / `Owned is checked`;
  reads back `match=any Status is not Done; Owned is checked`, the same as stored. `filters:Finished this year` reads back
  `Finished is after 2026-01-01`. The editor round-trips the model.

## Benchmarks

All on a 500-row collection, Release, `-BitBackground YES`, holding `bench`. The iPhone agent was using the Simulator during
these runs, so I also rebuilt the M6 base (938a611) and ran it under the same conditions as a same-day baseline.

| | M5 (results.md) | base today | M6 |
|---|---|---|---|
| Table open, p50 / p99 | 279 ms, 3.1 / 10.1 | 270–298 ms, 2.5–2.7 / 7.2–7.9 | 298–325 ms, 2.6–3.0 / 7.6–11 |
| Table, grouped by Status, Any filters | — | — | 294–306 ms, 2.7 / 8.4–8.6 |
| List open | 138 ms | 144 ms | 141–152 ms |
| Gallery open | 509 ms | 487 ms | 504–540 ms |
| Calendar open | 105 ms | 117–124 ms | 123–133 ms |
| Sort+filter pass / grouping pass | — | — | 2.3 ms / 0.2 ms |
| Long note scroll | 0 dropped, 0 height changes | | 0 dropped, 0 height changes |
| Typing p50 (Latin / Korean / structural), 3 runs | ~3 ms | | 2.8–3.0 / 2.4 / 3.1–3.3 ms |

On the first run the switcher measured itself once per try and cost about 10 ms per open. It now fits by label widths.
List headers are a row tall, so the tables keep fixed row heights. With those fixes the pane's own reload and layout take
about 5 ms of the open. M6 is still about 5–10% over the same-day baseline on table and gallery opens. That is about the
size of the run-to-run spread, and the M4/M5 table range was 270–330 ms. Grouping doesn't slow the open.

## Sync and the server

- `Server/src/validate.ts`: `FEATURES` adds `pageLinks` and `searches`. The validator accepts kind `search`, the field `query`
  (a string of at most 2,000 characters) and the property type `page`. Typecheck passes. Not deployed.
- On the client, ops for a saved search's page, and `props.*` values of type `page`, are **held** in the outbox while the
  server doesn't list the feature. They are not stripped or dropped. If a held value was coalesced with other fields (a
  body edit), it moves to an unsent row of its own (`Store.holdBack`) and the rest goes up now. Held rows go up on the
  first connect after the feature appears. Tests: `EngineTests.newKindsAndTypesWaitForTheServer` checks that the body goes
  up while the property and the saved search wait, that both arrive once the vault lists the features, and that the
  backlink follows.
- Held rows don't count for the Mac's App Nap hold or `waitUntilIdle` (meta `heldOps`).
- A full create now carries `query: null` (the op contract test is updated). The M5 server strips unknown fields, and the
  client strips `query` itself until `searches`.

## Proposed decisions beyond the plan

1. **Empty groups are left out**, including option groups with no rows and an empty "No …" group. Showing every option would
   be noise under filters. To start a row in an empty option, set the value.
2. **Row template body.** A new template's text is `# Row Template`, a constant, so two devices that make it write the same
   base for the merge. Remove Row Template moves it to the Trash, where nothing lists it. Making it again later starts it
   empty, without the old text.
3. **Mac view reorder** is Move View Left / Right in the views menu, because the stock segmented control doesn't drag.
4. **Page-link editing on the Mac** uses NSTokenField's own completion list (fuzzy by title), not the `[[` panel, because
   the token field owns its field editor. Tokens open their page from the token's menu (the stock disclosure arrow), not on
   a plain click.
5. **Saved searches are pages** in `Place.page(id)`, so history, restoration and Open in New Window work unchanged, and the
   content controller picks the results view by kind. Open Quickly also lists saved searches by name ("Saved Search").
6. **Front matter.** Keys a bit export writes (`id`, `kind`, `date`, `created`, `updated`, `icon`, `color`, `pinned`,
   `font`, `width`) are read as page settings only when the file has an `id:`. In other files, such as Obsidian notes,
   `created:` and `date:` are ordinary properties. Date-times become dates (their day). A loose page uses the vault
   registry's type for a known name, so select survives the round trip. A name that a collection has no column for is
   kept as a hidden row value, as M4-24 does for a moved row. A body without a heading first gets `title:`, or the
   file's name, as its title line.
7. **Dropped or pasted `.md` in the editor** become subpages (rows of a collection), and a link to each goes in where they
   landed. Other text files still insert their text (M5-26).
8. **`#tag` search.** `#a` matches `#a` and nested `#a/…`, not other tags that merely start with `a`. In Open Quickly,
   `#pre` lists the tags that start with `pre` until a whole tag is typed.
9. **Filter value for a page link** is stored as `[[Title|p:id]]`. The editor's field takes a title, and a title nothing has
   is kept as typed and matches nothing.

## Risks and things the lead should know

- **Worker deploy needed** (owner's OK) for page-link values and saved searches to leave the device. Until then they stay
  local, which is safe.
- **Mixed builds.** An M5 build decoding an M6 view list drops all of a view's filters if one has a new op. If an M5
  device then edits that view, it writes it back without `name`, `match` and `group`. Update both devices together.
- **iPhone (m6-b) should know:**
  - `PageTree.all` and `.pinned` include saved searches (kind `search`), so opening one must show results.
  - `Store.observeSearchResults(query)` is the live results query.
  - `BitTextViewCallbacks.openTag` and `.importMarkdownFiles` exist for tag taps and imports.
  - `MarkdownImport.run(urls, parent:)` is shared.
  - `CollectionSupport.optionsMenu` now uses tag suggestions for a Tags column.
  - `EditorEngine.Target` gained `.tag`.
- In-app snapshots can't draw the switcher, push buttons or the predicate editor's popups (see above). A real screen
  capture of those needs Screen Time's shield lifted.
- UserDefaults keys for scratch collections' current view and folds are written to the app's normal defaults domain, as the
  M4/M5 checks do.
