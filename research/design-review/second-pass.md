# Second pass: the screens the rendering audit only searched

Branch `sweep` (from `perf` at f89c3b1). Opus, for Fable's review; **nothing here is fixed**. The screens are the ones
the rendering audit's header lists as searched, not read (`research/perf/rendering-audit.md`, header and §3.3): the
sidebar, both Tasks screens, the diff views, Open Quickly, the Mac popovers, the iPhone Library, collection screen,
calendar, properties and revision sheets, `TableView+Mac`, `ValueCell+Mac`, `CalendarGrid+Mac`, `FilterEditor+Mac`.

Each got the audit's four checks: layout and sizing (resize while data changes), drawing (custom draws, cached colors,
row heights), light and dark parity, native craft (stock components and behaviors where they exist). I read each
file's layout and drawing code in full and compared it with the screenshots in [shots.md](shots.md). Marks as in the
audit:

- **[read]**: follows from the code alone.
- **[likely]**: the code and a screenshot fit; one step depends on framework behavior not observed directly.
- **[check]**: a risk in the code nobody has reported; needs a look in the running app.
- **[shot]**: seen in a screenshot of the running app (named), whatever the code says.

The Mac shots show inactive windows (the Mac was locked while they were taken, see [shots.md](shots.md)), so the
selection-color findings (S-2, S-5) stay [check]: they need a focused window.

Size: **E** easy (contained, under an hour), **I** intermediate (one file or mechanism, needs care), **H** hard.
Risk is the chance of breaking something that works.

## Findings

Shots are in [shots/](shots/) (index: [shots.md](shots.md)). "S-n" numbers continue nothing in the audit; Fable may
renumber them into its list.

### Sidebar (Mac)

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-1 | At Settings ▸ Appearance ▸ Sidebar icon size Small or Large, the counts (Today, Tasks, Bookshelf) stay 13 pt while the titles change size [likely] | `SidebarViewController.swift:794-796` | The count's font is fixed (`systemFontSize`); the title is the cell's `textField`, which AppKit sizes from `rowSizeStyle = .default` | Give the count the title's font after AppKit sets it (in `outlineView(_:viewFor:item:)`, `count.font = cell.textField?.font`), monospaced digits through a font descriptor | E | None |
| S-2 | A selected row's count is gray on the accent selection [check] | `SidebarViewController.swift:794` | Only the cell's `textField` and `imageView` get the emphasized background style; the count is a third label with an explicit `secondaryLabelColor` | Override `backgroundStyle` in `SidebarCell` and switch the count to `alternateSelectedControlTextColor` while emphasized, as the title does by itself | E | None |
| S-3 | At the Large sidebar size, wide symbols may crowd the title [check] | `SidebarViewController.swift:805` | The icon slot is a fixed 22 pt (kept so titles align) | Size the slot from the row size style (Small 18, Medium 22, Large 26), keeping one slot per style | E | Low |

The tree itself now applies differences (rend-a), so the audit's #19 is settled; nothing else in the sidebar draws.

### Tasks (Mac and iPhone)

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-4 | Mac: a task written in a daily note reads its day twice ("Tuesday, December 1" under the title, "Today" on the right); the iPhone says "Journal" or nothing [read, shot `mac-tasks-*`] | Mac `TasksViewController.swift:407`; iPhone `TasksViewController.swift:83-91` | The source label is written twice, and only the iPhone has the daily-note rule | One rule in `Apps/Shared` (the source label for a task: a row's collection, "Journal" for another day's note, nothing for that day's own note, else the page title); both cells render it | E | None |
| S-5 | Mac: a selected task's due date stays red and its page name gray on the blue selection [check] | Mac `TasksViewController.swift:404-411` | The cell sets explicit colors; its labels aren't the cell's `textField`, so the emphasized style doesn't reach them | Recolor in `backgroundStyle`'s `didSet` (white-ish `alternateSelectedControlTextColor` while emphasized) | E | None |
| S-6 | Mac: the empty state's line "Tasks you write as - [ ] and dated collection rows show up here." runs past both edges of a narrow pane [read] | Mac `TasksViewController.swift:24`, `:62-79` | A single-line label, centered, with no width limit | `NSTextField(wrappingLabelWithString:)`, centered, `leading ≥ 20` and a 360 pt max width; the iPhone's wording ("Tasks you write in any page (- [ ]) and dated rows of your collections show up here.") on both | E | None |
| S-7 | Mac rows are one line (a long task truncates); iPhone rows wrap to three lines [read] | Mac `:180-183` (fixed 44), iPhone `:83` | Different row models | Mac: two lines and automatic row heights, or keep one line and show the full text in a tooltip. Parity call for Fable | I | Low |
| S-8 | Group headers show an open count on the Mac (Overdue 6) and none on the iPhone [read] | Mac `TaskHeaderCell`, iPhone `:63-67` | Written separately | Show it on both (`prominentInsetGroupedHeader` has `secondaryText`) or neither | E | None |
| S-9 | iPhone: nothing visible; a dictionary of checkbox buttons grows by one per configure and is never pruned [read] | iPhone `TasksViewController.swift:20`, `:106-112` | A new `UIButton` per configure, stored by task id | Keep one button per cell (the accessory is per cell) and look it up from the cell; prune on snapshot | E | None |

### Revision diff (Mac sheet, iPhone sheet)

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-10 | Mac: Revert To's diff is a fixed 760 × 520 sheet; on a big window a long diff scrolls in a small box [read] | `RevisionDiff.swift:17`, `:111` | `preferredContentSize` fixed; the sheet isn't resizable | Resizable sheet with that size as its minimum (the row heights already follow the width, `viewDidLayout`) | E | Low |
| S-11 | iPhone: at the medium detent the diff sheet is glass over the page; in dark the "+2 −2" counts are faint [read, shot `ios-revisions-dark`] | `RevisionSheet.swift:26`, `:37-39`, `:55` | The audit's #4 in another sheet: `.systemBackground` at a partial detent composites over the page | Whatever rend-a settled for Settings and Aa (opaque grouped background), applied to every sheet with a list: revisions, filters, Add Property, Reorder | E | Low |

### Open Quickly (Mac)

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-12 | The query field has no clear button and no search-field behaviors (Esc clears before it closes, recent queries) [read] | `QuickOpenController.swift:12`, `:59-70` | It's an `NSTextField`; the header comment says `NSSearchField` | A borderless `NSSearchField` (its cell's search and cancel buttons sized for 22 pt), or correct the comment if the plain field is deliberate | E | Low |
| S-13 | The slab's tint may not follow a light/dark switch while open [check] | `QuickOpenController.swift:58` | `windowBackgroundColor.withAlphaComponent(0.55)` is made once | Re-set the tint in `viewDidChangeEffectiveAppearance` of the content view | E | None |
| S-14 | Nothing visible; each row view is created fresh on every reload (each keystroke) [read] | `QuickOpenController.swift:256` | `rowViewForRow` returns a new `HighlightRowView` | Reuse by identifier | E | None |

### Mac popovers (Aa, Icon & Color)

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-15 | The Default swatch's white "A" is hard to read with a yellow or light accent [read] | `PagePopovers.swift:376-384` | White on `controlAccentColor` | Draw the "A" in `labelColor` on light accents (luminance check), or mark Default with a ring instead | E | None |
| S-16 | The selected swatch's ring (1.5 pt, `tertiaryLabelColor`) is barely visible in dark [check] | `PagePopovers.swift:370-374` | Low-contrast ring | `secondaryLabelColor` at 2 pt, as Reminders' color picker | E | None |

### iPhone Library

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-17 | On an empty vault the Library shows a "Pages" header with nothing under it [shot `ios-library-empty-*`] | `LibraryViewController.swift` (sections) | The section is kept with no items | Leave the section out when empty, or one quiet row ("No Pages", New Page) | E | None |
| S-18 | A Recent card's "5 minutes ago" goes stale while the Library stays open [read] | `LibraryViewController.swift:651` | The relative date is formatted once, at configure | Reconfigure the recent items on appear and once a minute while visible (`reconfigureItems`, cheap) | E | None |
| S-19 | Recent cards' corners are a fixed 26 pt to match the lists around them [check] | `LibraryViewController.swift:615` | Hard-coded to iOS 27's inset-grouped radius | Take the radius from the list's own background configuration so a system change carries over | E | None |

### iPhone collection screen and calendar

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-20 | The ⋯ menu (and the editor's) scrolled its last rows out of sight | `CollectionViewController.swift`, `EditorViewController.swift`, `Sheets.swift` | UIKit caps a bar button's menu at about 520 pt (11 rows) | **Fixed in this branch** (sweep-3): Pin, Move, Duplicate as one row of three, a View submenu, Properties with the row template, one Export submenu | E | Low |
| S-21 | Table view: the column names scroll away with the rows [read] | `TableGridLayout.prepare`, `CollectionViewController.swift:964` | The column header is placed once at the top of the content | Pin it under the tab bar once scrolled past (as the group headers are pinned sideways), the way Numbers keeps a header row | I | Low |
| S-22 | Table view: the last visible column is cut at the screen edge with no fade on first show [check, shot `ios-collection-table-*`] | `CollectionViewController.swift:739-765` | `updateFades` runs from scroll and layout; the right fade may not be in place before the first scroll | Run `updateFades` after the first layout pass with the real content size | E | None |
| S-23 | Calendar view: the chosen day's title and New Page sit under the toolbar when the screen opens [shot `ios-collection-calendar-dark`] | `CollectionCalendar.swift:43` | A fixed 550 pt month cell plus the day's rows, with the toolbar floating over the bottom | Fine if it scrolls clear (it should, the content inset includes the toolbar) [check]; otherwise add the toolbar height to the bottom inset | E | None |
| S-24 | Mac calendar: moving the pointer across days redraws all 42 days' text each time [read] | `CalendarGrid+Mac.swift:31`, `:127-158` | `hovered` sets `needsDisplay = true` for the whole view | Invalidate only the old and new cells' rects (`setNeedsDisplay(cellRect(i))`) | E | None |
| S-25 | Weekday names center on their columns on iPhone and sit right-aligned over the numbers on the Mac [read] | `CollectionCalendar.swift:174`, `CalendarGrid+Mac.swift:129-134` | Two layouts (both deliberate) | Parity call: Calendar.app does each platform's way, so keep; noted for the review | E | None |
| S-26 | Nothing visible; `TableGridLayout` registers its supplementary classes on every `prepare()` [read] | `CollectionViewController.swift:955-956` | Registration inside `prepare` | Register once when the layout is installed | E | None |
| S-27 | The edge fades use `traitCollectionDidChange` (deprecated since iOS 17) [read] | `CollectionViewController.swift:735`, `CollectionCells.swift:417` | Older API | `registerForTraitChanges([UITraitUserInterfaceStyle.self])`, as `TasksLeftView` does | E | None |

### iPhone properties grid and sheets

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-28 | Property rows are 34 pt high; the label (a menu) and the value are small targets [read, shot `ios-properties-*`] | `PropertiesViews.swift:24` | Compact rows chosen to keep the grid short | 44 pt rows (Apple's minimum target), or keep 34 pt and extend each control's hit area to 44 | E | Low (pages shift down) |
| S-29 | Long property names truncate at 104 pt ("Author pa…") [shot `ios-properties-*`] | `PropertiesViews.swift:25`, `:122` | A fixed label column | Size the column to the longest name up to about 40 % of the width | E | None |
| S-30 | Nothing visible; a value change rebuilds every label and value view of the grid [read] | `PropertiesViews.swift:48-53`, `rebuild()` | `.values` changes fall through to `rebuild()` when no field is editing | Update the changed values in place; rebuild only on schema changes | I | Low |
| S-31 | Unlinked Mentions show a table row's pipes ("\| The Remains of the Day \| Kazuo…"), on both platforms [shot `ios-properties-*`, `mac-properties-*`] | `PageText.snippet`, `PageText.swift:218` | `plainLines` keeps a table row's markup | Snippet a table row as its cells joined by spaces (the parser knows the line is a table row) | E | None |

### Mac table block, value cells, filter editor

| # | What the owner sees | Where | Cause | Proposed fix | Size | Risk |
|---|---|---|---|---|---|---|
| S-32 | While a cell is being edited, an edit elsewhere in the same table (sync, the other pane) doesn't show until editing ends [read] | `TableView+Mac.swift:97-101` | `update` keeps the model and skips the reload to protect the field being edited | Reload every other row (`reloadData(forRowIndexes:columnIndexes:)` minus the editing cell) | I | Low |
| S-33 | Long text values in collection tables are cut at the column edge with no ellipsis [likely] | `ValueCell+Mac.swift:113-117` | `isScrollable = true` disables tail truncation | Scrollable only while editing (`controlTextDidBeginEditing` / `EndEditing`) | E | None |
| S-34 | The filter editor lets you make a nested group (⌥ on +), which is flattened on save without a word [read] | `FilterEditor+Mac.swift` `filters(from:)` | The stock editor offers compound rows; the model has one level (All or Any) | Leave the compound row template out after the root, so the editor can't offer nesting | E | Low |
| S-35 | Nothing visible; the popover's height adds fixed 8 + 8 + 22 + 10 for its chrome [read] | `FilterEditor+Mac.swift:101` | Hand sums | Fitting size of the stack | E | None |

### Editor elements seen in the shots (Fable's area, for the review)

Not in the searched list, but the "Markdown elements" shots show them; most are the audit's #14 and #15 already:

- `~~strike~~`, `==highlight==`, `[text](https://…)` and `[!tip]` callouts show as source in the editor on both
  platforms (print and share pages render them). Web links and strike aren't in the audit's list. [shot `ios-elements-2`, `-3`]
- A nested quote shows `> ` as text inside the outer quote's bar (#15). [shot `ios-elements-3`]
- Dates show as ISO (`2026-12-04`) in the chip, while Tasks and the footer say "Friday" or "Dec 4". [shot `ios-elements-2`]
- iPhone: tapping a table cell to edit it moves the whole table about 20 pt to the right while the cell is open.
  [shot `ios-table-cell-edit-light` against `ios-elements-3-light`]
- iPhone: a blank journal day (empty store) has no placeholder; the day is an empty band under its title. [shot `ios-journal-empty-*`]
