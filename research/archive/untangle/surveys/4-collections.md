# Survey 4: collections, calendar views, properties, tables (Mac and iPhone)

Paths are relative to the repo root. Short names used below: **Pane** = `Packages/BitTextKit/Sources/BitTextKit/CollectionPane+Mac.swift`,
**CS** = `.../BitTextKit/CollectionSupport.swift`, **CalMac** = `.../BitTextKit/CalendarGrid+Mac.swift`, **PropMac** = `.../BitTextKit/PropertiesView+Mac.swift`,
**TblMac** = `.../BitTextKit/TableView+Mac.swift`, **TbliOS** = `.../BitTextKit/TableView+iOS.swift`, **Cells** = `.../BitTextKit/TableCells.swift`,
**CVC** = `Apps/iOS/CollectionViewController.swift`, **CaliOS** = `Apps/iOS/CollectionCalendar.swift`, **PropiOS** = `Apps/iOS/PropertiesViews.swift`,
**TEd** = `Apps/iOS/TableEditor.swift`, **Props** = `Packages/BitKit/Sources/BitKit/Store/Properties.swift`, **SC** = `.../BitKit/Store/Store+Collections.swift`,
**M5** = `.../BitKit/Store/Store+M5.swift`, **Pipe** = `.../BitKit/Markdown/PipeTable.swift`.

## 1. Map

**Props (BitKit, 384 lines)**: the data model.
- `PropType` (7 cases, `title`, `symbol`), `PropValue {type, value: JSONValue}` with `.text/.number/.date/.select/.multi/.checkbox/.url`, `string/number/bool/strings/isEmpty`, `coerced(to:)`, `display`, `formatted` (grouped numbers), `format(_:)`, `json`, `init?(json:)`.
- `PropDef {key,name,type,options}` + `newKey()`; `CollectionView {id, kind, sort, filters, visible, dateKey}` with `Kind` (table/list/gallery/calendar), `Sort`, `Filter.Op`, `defaults`, `complete(_:)`.
- `CollectionRow` (+ `value(_ def:)`, `displayTitle`); `CollectionQuery.apply(view, schema:, rows:)` (filter + sort, empty last); `ShareSetting`; `Page.propertyRows(schema:)`.
- Used everywhere: both apps, BitTextKit, HTMLRenderer, MarkdownExporter (`CollectionCSV`), ShareService, Store+Sync.

**SC (BitKit, 189)**: `Store.setProp/renameProp/createCollection/setCollection/setSchema/setViews/schema(forRow:)/collectionRows/observeCollection/addRow(to:title:props:)/aliases/setShare/sharedPages/observeShared`;
`CollectionSnapshot {page, rows; schema; views (= CollectionView.complete(page.views), recomputed per access)}`; a 5000-entry row-preview cache keyed by `updatedAt` (M4-16).

**M5 (BitKit, the calendar part only)**: `MonthGrid(year:month:firstWeekday:calendar:)` with `cells: [String?]` (leading nils), `adding(months:firstWeekday:)`, `containing(_:firstWeekday:)`;
`CollectionQuery.calendarDate(view, schema:)` (view's `dateKey` else first date column), `CollectionQuery.byDay(view, schema:, rows:)`. Also `canMarkDone/doneWords/setRowDone`, `propertyRegistry()`, `setPropOrder`, `addProp`, `Page.orderedPropKeys()`.
No test touches `CollectionQuery`, `MonthGrid`, `calendarDate` or `byDay` (grep of `Packages/*/Tests`).

**Pipe (BitKit, 259)**: `PipeTable {header, align, rows, widths, types, sort}`, `normalize()`, `parse(_:)`, `cells(_:)`, `markdown()`, `attributeLine`, `displayOrder()`, `effectiveType(_:)`, `number(_:)`; `TableBlock`; `MarkdownDocument.tableBlocks/tableBlock(containingLine:)`. Tested in ParserTests (parse/displayOrder/round trip).

**CS (BitTextKit, shared, 291)**: `enum CollectionSupport`
- Globals: `nonisolated(unsafe) static var store: Store?` and `firstWeekday: @MainActor () -> Int`, both set in `Apps/Shared/AttachmentServices.swift:14-15`.
- Current view per device in `UserDefaults` `BitCollectionView.<id>`: `currentViewId`, `setCurrentViewId`, `currentView(_ snap)` (reads the **`-BitCollectionKind`** bench/screenshot default), `view(_ kind:, in:)`.
- Writes (all `Task { try? … }`): `write(_:)`, `save(_ view:, in:)`, `saveSchema`, `setValue(_:row:key:)`, `addOption(_:to:in:)`.
- Menus as data: `struct MenuItem`, `sortMenu`, `filterMenu`, `label(_ filter)`, `addPropertyMenu(snap, named:)`, `propertyMenu(def, snap:, view:, ask:)`, `hiddenMenu`, `columns(snap, view:)`, `filterTitle`, `nsMenu(_:)` / `uiMenu(_:title:)`, `text(_ PropValue?)`.
- Used by Pane, PropMac, CVC, PropiOS, iOS/Mac EditorViewController, AttachmentServices.

**Pane (BitTextKit, Mac, 1325)**: `public final class MacCollectionPane: NSView` (table/list/gallery/calendar for a collection page and for `bit-view` blocks).
- API: `init(collectionId:theme:)`, `onOpen`, `onHeightChange`, `fixedViewId`, `maxRows`, `onChangeView`, `onRemove`, `theme`, `snap`, `fittingHeight(width:)`. Hosted by `Apps/Mac/EditorViewController.swift:184` (page) and `BitTextView+Mac.swift:279-297` (blocks, `maxRows = 8`).
- Also defines `ValueCellOwner` protocol, `BarPopUpButton`, `PaneTableView`, `TitleCell`, `ValueCell` (stock control per type, shared with PropMac), `DatePickerController` (ISO in/out popover), `ListCell`, `GalleryCard`, `SkeletonView`, `CardView`, `NSColor.bitIcon(_:)`.
- Debug hooks: `probeCursors` (`-BitShow cursors`), `hitProbes` (`-BitShow hits`), `recording(_:)`, used by `OverlayChecks+Mac.swift`.

**CalMac (BitTextKit, Mac, 277)**: `final class CalendarGridView: NSView, CursorProviding`: one drawn month (six weeks, 42 days from `grid` + `firstWeekday`), chips, "+N more" menu, double-click adds.
API: `grid`, `firstWeekday`, `byDay`, `today`, `compact`, `onOpen`, `onNew`, `static height(compact:)`, `days`, `cellRect`, `chipRect`, `index(of:)`, `hit(at:)`. Used only by Pane.

**PropMac (BitTextKit, Mac, 567)**: `public final class MacPropertiesView`: Q-E grid under the title.
- API: `update(page:collection:)`, `fittingHeight`, `theme`, `onHeightChange`, `addMenu()`, `showForScreenshot(_:name:)` (`-BitShow propreorder|addproperty`), `static first(in:)`, `probeCursors`.
- Pieces: `PropertyLabel` (click vs drag), `GhostCard`, `InsertionLineView`. Used by `Apps/Mac/EditorViewController.swift:14,162-200`, `Apps/Mac/AppDelegate.swift` (screenshots).

**TblMac (BitTextKit, Mac, 678)**: `final class BitTableView: NSView` (pipe table as `NSTableView`; `onChange(PipeTable)`, `onDelete`, `update(table:theme:force:)`, `editingCell`).
Also hosts helpers used by Pane: `CellField`, `QuietHeaderView`, `QuietHeaderCell(leadingInset)`, `RulesView`, `HoverButton`, `MenuClosure` (used by CS and CalMac too), `EdgeFade` (Mac). Host: `BitTextView+Mac.swift`.

**TbliOS (BitTextKit, iOS, 423)**: `final class BitTableGrid: UIView` (drawn grid, in-place field editing M4-1, context menu; `onEdit/onChange/onDelete/onReveal/onFieldResigning`, `margins`), `GridCellField`, `GridContent`, `public enum EdgeFade` (iOS; also used by PropiOS). Host: `BitTextView+iOS.swift`.

**Cells (BitTextKit, shared, 86)**: `enum TableCellText`: `attributed(raw, theme:, header:, align:)` (inline markdown → attributed), `naturalWidth`, `columnWidths(table, theme:, available:, padding:)`. Used by TblMac, TbliOS, Pane (header cells).

**CVC (iOS, 1462)**: `final class CollectionViewController: UICollectionViewController` (M5-12: the page's live text, view tabs, rows; toolbar Sort/Filter/Show By/New; ⋯ menu: Add Property, Properties, Share, CSV, Turn into Page).
- Also: `enum PageRouter.controller(for:)` (used by Library, Tasks, Editor, Journal), `TableGridLayout`, `HeaderCell`, `TableHeaderRow`, `TableRowCell`, `CardCell` (also used by LibraryViewController, PropiOS), `SkeletonGlyphView`, `DateSheet` (also PropiOS), `UIColor.bitIcon(_:)`.
- Bench hook: `-BitSeedCollection N` turns on `benchLog` timings (CVC:56, 203, 253).

**CaliOS (iOS, 342)**: `CalendarMonthCell` (header, weekday letters, 3-page sideways pager, chosen-day title; `configure(month:byDay:selected:firstWeekday:animated:)`, `onPick/onMonth/onToday`), `CalendarMonthPage` (`static columnEdges(left:right:scale:)`), `CalendarDayView`, `ChipLabel`. Used only by CVC.

**PropiOS (iOS, 746)**: `PropertiesGridView` (`update(page:collection:)`, `addMenu()`, `presentAddSheet`, `showForScreenshot`, `fittingHeight`, `host`), `EmbeddedCollectionView` (`bit-view` on iPhone, 6 rows, calendar → coming dated list; used by iOS Editor/Journal/CVC), `TagPills.image`, `AddPropertySheet`, `ReorderPropertiesSheet`.

**TEd (iOS, 264)**: `TableEditorController` (structure sheet for a pipe table: columns, align, rows, sort; Done writes back), `FieldCell`. Opened from iOS Editor, Journal, CVC (`textView.callbacks.editTable`).

## 2. Problems

### Copies of logic between Mac and iPhone (hidden links)

- **CVC:525-534 / Pane:527-539**: the new-row defaults (calendar date from `dateDef`/`calendarDate`, each `.is` filter's value with the multi-select case, each `.checked` filter → `.checkbox(true)`) are the same 9 lines twice; M4-6's rule lives in no shared place. [hidden]
- **Pane:516-521 / CVC:760-762**: "today if the shown month contains it, else the month's first day" is written twice (Mac New, iPhone page turn). [hidden]
- **CalMac:68-80 / CaliOS:231-241**: the six-week (42-day) expansion of a `MonthGrid` is computed twice, differently. The Mac uses a Gregorian `Calendar` and compares components for `inMonth`; the iPhone uses `DailyNotes.adding` (Calendar.current) and `hasPrefix("yyyy-MM")`. `MonthGrid` itself builds `cells` with `Calendar.current` (M5:421), and both views only read its leading-nil count. [hidden]
- **CalMac:87-89 / CaliOS:204-207**: the pixel-rounded 7-column model (M5-13 "one pixel-rounded 7-column model") is the same formula `(i·w/7·scale).rounded()/scale` in two functions (`columnX`, `columnEdges`). [hidden]
- **CalMac:154-158 / CaliOS:116-119**: weekday-header rotation `symbols[(i + firstWeekday - 1) % 7]` copied. The symbol set differs on purpose (short vs very short). [hidden]
- **Pane:356-365 / CaliOS:129-131**: the month title is a `DateFormatter("MMMMy")` on the Mac and `.formatted(.dateTime.month(.wide).year())` on the iPhone. Both mean the same thing, in two forms. [hidden]
- **Pane:1097-1103 / CVC:1401-1407**: identical `yyyy-MM-dd` Gregorian POSIX formatters in `DatePickerController` and `DateSheet`, while `DailyNotes.isoDate/date(fromISO:)` (`DailyNotes.swift:8-17`) does the same with `Calendar.current`. That makes three ISO date converters with two calendar rules. [hidden]
- **Pane:1306-1323 / CVC:1444-1461 / `Apps/Shared/AppServices.swift:163-178`**: the IconColor → system color table exists three times (`NSColor.bitIcon`, `UIColor.bitIcon`, `IconColor.platformColor`). CaliOS:297 already uses `platformColor` while CVC:605,779 use `bitIcon`. [hidden][surplus]
- **`Apps/Mac/CompletionController.swift:434-444` / TblMac:636-646**: `MenuAction` and `MenuClosure` are the same class. [surplus]
- **Pane:294 / PropiOS:396 / `HTMLRenderer.swift:320`**: "the view a `bit-view` block names: by id or by kind raw value" is copied three times. The fallback differs: `views[0]` in the apps, `CollectionView(kind: .table)` in share HTML. [hidden]
- **PropiOS:401-407 / `HTMLRenderer.swift:455-460`**: "calendar as a dated list" (`byDay` flattened and sorted by day) is written twice. iPhone keeps today onward and 6 rows; share HTML keeps all days. [hidden]
- **Pane:699-703, Pane:760-763, CVC:616-621, PropiOS:421-424**: the row's meta line (first N columns' `CollectionSupport.text`, joined ", ") is written four times. Mac list and iPhone list/gallery/calendar replace a checked checkbox with the column's name. Mac gallery and iPhone `bit-view` don't, and show "✓". [hidden]
- **Value commit rules, four copies**: Pane:724-744, PropMac:416-436, CVC:1234-1244, PropiOS:318-329. Each does NFC + trim, treats empty as nil, parses numbers with `PropValue.text(t).number`, and reverts on bad input. The copies differ: the Mac pane splits multi-select by comma when it has no tokens, PropMac doesn't. PropMac keeps a typed empty value on loose pages, while the Mac pane, being a collection, never needs to. The iPhone copies re-display `formatted` and the Mac ones `display`. [hidden]
- **Loose-page clears differ by platform**: PropiOS:217-223 `set` turns any nil into a typed empty value, so a loose page keeps the property. PropMac:491-494 passes nil straight to `setProp`, so on the Mac, unchecking a checkbox (Pane:1050), picking "—" in a select (Pane:1066) or Clear in the date popover (Pane:1073) **removes the property from a loose page**. Only the text path (PropMac:433-434) keeps it. The comment at PropMac:492 describes something else. [hidden]
- **Options menus (select / multi-select), three copies**: CVC:1180-1208 (`optionsMenu`), PropiOS:252-281, and the Mac `ValueCell` popup at Pane:973-985. Each builds "options + current values not in the options" with "New Option…" → `addOption` + set. The iPhone copies are line-for-line equal, except that an empty multi-select becomes `nil` in CVC and `.multi([])` in PropiOS. [hidden]
- **iPhone value controls**: the checkbox button configuration (CVC:1137-1146 / PropiOS:240-251) and the text field setup (no smart quotes or dashes, no inline prediction, no Writing Tools, keyboard and autocapitalization per type) (CVC:1121-1131 / PropiOS:292-306) are the same code twice. [hidden]
- **Loose-page property label menus**: PropMac:248-274 and PropiOS:197-214 both build Rename… (`renameProp`), Type (`setValue(coerced)`) and Remove Property. The Mac adds Move Up/Down, the iPhone Reorder…. [hidden]
- **Registry and Add Property logic, copied between PropMac and PropiOS**:
  - `withRegistryOptions`: PropMac:75-85 / PropiOS:66-75.
  - `suggestedProperties` / `suggestions`: PropMac:311-314 / PropiOS:78-81.
  - `addProperty(named:type:)` (registry options, duplicate-name guard, `addProp` for a loose page): PropMac:319-332 / PropiOS:112-123.
  - The unchanged-rows check in `update(page:collection:)`: PropMac:52-71 / PropiOS:50-62.
  - Applying a new order (`commitOrder` vs the reorder callback): PropMac:223-231 / PropiOS:128-136.
  - `addMenu`: 6 suggestions + Type submenu on the Mac, 5 suggestions on the iPhone (PropMac:294-308 / PropiOS:85-93).
  
  None of this is platform UI. [hidden]
- **"Add Date Property" naming**: Pane:572-579 picks the first free name of Date/Due/When. CVC:303-305 always appends "Date", which can make a second "Date" column. [hidden]
- **Switching views, three copies**: Pane:509-512, CVC:397-399, CVC:498-503 all do `view(kind)` → `setCurrentViewId` → `save if new`. [hidden]
- **Collection prompts**: Pane:600-615 and PropMac:401-412 are two `NSAlert` prompts. Only the pane's handles multiline options (wrapping, `usesSingleLineMode = false`), so "Edit Options…" from a row's label on the Mac shows a 96 pt single-line field. CVC:548-554 and PropiOS:143-149 are two almost identical `UIAlertController` prompts. [hidden]
- **Booktabs look, four drawings**: TblMac:597-617 (`RulesView`), TbliOS:384-393 (`GridContent`), CVC:1024-1030 (`TableHeaderRow.draw`), CVC:1246-1256 (`TableRowCell.draw`). The constants are the same (firm rule 0.55 at 1 pt, header rule 0.3, separator hairlines), except the header rule: Mac `max(hair, 0.75)`, iPhone `0.67`. [hidden]
- **Header sort chevron, three drawings**: TblMac:579-587, TbliOS:372-379 and CVC:1005-1008 each draw `chevron.up/down` at 9 pt semibold, leading when right-aligned. [hidden]
- **Table cell padding**: `bodySize * 0.45` on the Mac (TblMac:140, Pane:673) and `bodySize * 0.5` on the iPhone, computed twice in one file (TbliOS:86, TbliOS:153). [hidden]
- **Tab/Return cell navigation**: TblMac:271-283 (`move(from:column:by:)`) and TbliOS:199-227 (`move(by:addingRows:)`) are the same index arithmetic (`row·n + c + step`; past the end, append a row and continue at its first cell). [hidden]
- **Column insert/delete fix-ups**: TblMac:404-427 inserts and removes `widths`, `types` and the sort index. TEd:125-128 (add) and TEd:147-151 (delete) handle widths and sort but **not `types`**. So deleting column k on the iPhone leaves `types` shifted: `normalize()` trims the last entry, not entry k. Example: `types=t,n` with column 0 deleted leaves the number column typed text. [hidden]
- **"Column N" placeholder name, five copies**: TbliOS:162, TbliOS:252, TEd:47, TEd:91, TEd:94. [hidden]
- **Edge fades**: `EdgeFade` (Mac) at TblMac:654-677 and `EdgeFade` (iOS) at TbliOS:403-422 are the same mask algorithm (28 pt vs 18 pt). CVC:626-709 has a third, deliberately different fade (comment: a mask would show the window). [hidden]
- **"Same key again flips the direction"**: CS:101-103 (collection sort menu), CVC:805 (iPhone header tap) and TbliOS:256 (pipe-table sort menu). [hidden]
- **Per-type default column widths**: Pane:397-407 and CVC:864-875 are parallel switches with different numbers (e.g. checkbox 70/76, title 210/176). Probably per platform on purpose; noting the pair. [hidden]
- **Number parsing, two rules**: `PropValue.number` (Props:60) strips commas; `PipeTable.number` (Pipe:194-197) also strips `$€₩£%` and spaces. A "1,800 원" or "$12" cell sorts as a number in a pipe table but not in a collection. [hidden]
- **Starter schema**: `["Not started", "In progress", "Done"]` is written twice (SC:36 and SC:47). `setCollection` leaves out the Date column that `createCollection` adds. [hidden]
- **Number display**: Mac table and grid cells show `display` (ungrouped "1800000", Pane:967). iPhone cells show `formatted` ("1,800,000", CVC:1172, PropiOS:294). [hidden]
- **First weekday, two routes**: the Mac pane reads `CollectionSupport.firstWeekday()` (Pane:343, 559), the iPhone reads `JournalSettings.firstWeekday` directly (CVC:36, 733, 746, 751, 759, 766). The property date pickers (Pane:1105-1111, CVC:1409-1414) ignore the setting; the Go to Date pickers (`MainWindowController.swift:141`, `JournalViewController.swift:680`) apply it. [hidden]
- **Store access, two routes**: BitTextKit and PropMac go through `CollectionSupport.store` (a `nonisolated(unsafe)` global set in `AttachmentServices.swift:14`, a file about attachments). The iPhone views use `App.store` (PropiOS:68, 80, 115; CVC:102, 537). [hidden]

### Needless links

- **PropMac:246 / PropiOS:195**: the grids remove "Hide in This View" from `CollectionSupport.propertyMenu` by **matching its title string**. Renaming the item breaks both. [needless]
- **Pane:605 / PropMac:408**: the prompt decides "multiline" with `title.hasPrefix("Options")`, a string that CS:195 happens to send. [needless][hidden]
- **PropMac:235-237 / PropiOS:48**: the grids build a fake `CollectionSnapshot(page:, rows: [])` only to call menu builders that need the page id, schema and views. The CS API takes a whole snapshot it doesn't use. [needless]
- **CVC:1034**: `TableHeaderRow` finds its controller through `(superview as? UICollectionView)?.delegate as? CollectionViewController`, though `configure` already passes an `onTap` closure. [needless]
- **CVC:1047, 1101, 1200-1219**: `TableRowCell` holds the whole `CollectionViewController` (calling `open`, `ask`, `set`, `addOption`, `pickDate`). `TableGridLayout` (CVC:846, 883-890) reads `owner.headerHeight/tableColumns/rowCount`. The Mac has a small `ValueCellOwner` protocol (Pane:786-790); the iPhone has none. [needless]
- **Pane:68, 237 / TblMac:620-632**: `HoverButton(label: nil)` means "Add Column" in its accessibility label and tooltip. The pane reuses it for Add Property and overrides only the tooltip, so the accessibility label still says "Add Column". [needless]
- **TblMac:572-578**: `QuietHeaderCell.leadingInset` exists for the collection pane's title column only (Pane:387). [needless]
- **TblMac (whole file)**: it is a grab bag that also holds `RulesView`, `QuietHeader*`, `HoverButton`, `MenuClosure` and `EdgeFade` for Pane, CS and CalMac. CS (shared) depends on a type defined in a Mac table file. [needless]
- **MonthGrid (M5:415-441)**: it doesn't keep its `firstWeekday`, so every `adding(months:firstWeekday:)` call passes it again (CaliOS:122, 152; CVC:759; Pane:560). Its `cells` model (leading nils) is not what either view draws (six full weeks). [needless]
- **Props:237-243 + CS:39-41 + Pane:505,511 / CVC:399,502**: `snap.views` is recomputed on every access, and `CollectionView.defaults` mints **random ids** for table/list/gallery when `page.views` is nil (e.g. after a sync `views: null`, Store+Sync:385). So `view(kind)` and the following `snap.views.contains(id)` see different ids, `currentViewId` never matches, and the "save if new" branch fires only by accident. When views are non-nil, `complete` guarantees every kind, so `?? CollectionView(kind:)` (CS:40) and the "save if new" branches (Pane:505, 511; CVC:399, 502) are dead. [hidden][surplus]

### Surplus

- **CS:171**: `options: type == .select || type == .multiSelect ? [] : []` has identical branches.
- **Props:240**: `kind == .calendar ? .init(id: "calendar", …) : .init(id: kind.rawValue, …)` produces the same id both ways.
- **Pane:595**: `.map { var m = $0; m.inline = false; return m }` over `hiddenMenu` items, which are never inline.
- **Pane:606**: `multiline ? NSTextField(string: value) : NSTextField(string: value)` has identical branches.
- **Pane:547-548**: `openCollection` and `titleClicked` are the same function.
- **Pane:423**: `case .list, .calendar:` in `fittingHeight`; calendar returns earlier (Pane:415-418).
- **Pane:944**: the `ValueCell.configure(fontSize:)` parameter is never passed (grep).
- **Pane:1268 / CVC:1367**: `SkeletonView.radius` / `SkeletonGlyphView.radius` are never set.
- **Pane:711-718 / CVC:819-824**: `set` / `addOption` are pass-throughs to `CollectionSupport` (needed only to satisfy `ValueCellOwner`).
- **CVC:394-403, 412**: the View pull-down (`kinds`, `viewItem`) is built on every snapshot and then discarded (`_ = viewItem`).
- **CVC:506-508**: `headerContent` has no caller (grep). Its doc ("for the table layout's sizing cell") is stale.
- **CVC:858**: `register(TableHeaderRow.self, forDecorationViewOfKind: "unused")`.
- **CVC:959**: `HeaderCell.configure(_ page:, …, kind:)` takes `page` and `kind` and ignores them.
- **CaliOS:111**: the `configure(… animated:)` parameter is never read. CVC:728-729 promises "a crossfade for a month" that doesn't exist.
- **TblMac:354**: `if let storageRow, table.rows.count > 1 || !table.rows.isEmpty` is always true once `storageRow` is non-nil.
- **TEd:187**: an empty `textFieldDidChangeSelection`.
- **TEd:206**: `s == 0 ? r + 1 >= table.columnCount : r + 1 >= table.columnCount` has identical branches.
- **Pane:313-314**: `reload()` reloads the table, list and gallery on every snapshot, whichever is shown. This may be wasted work on 500-row collections (M4-16); not measured.

### Correctness found while reading

- **CVC:1210-1220**: `TableRowCell.toggle()` and `pickDate()` find their column with `kinds.firstIndex(of: .checkbox/.date)`, not the tapped control. In a table with two checkbox (or two date) columns, tapping the second toggles or edits the **first**. [hidden]
- **TEd:147-151**: deleting a column leaves `types` shifted (above).
- **PropMac / Pane ValueCell**: on the Mac, clearing a non-text value removes the property from a loose page (above).
- **Pane:230, TblMac:83**: the `boundsDidChange` block observers are added without keeping the token, so they are never removed. With `[weak self]` they're harmless but pile up per pane and table created.

## 3. Special cases

- **CS:32-34**: `-BitCollectionKind <kind>` is read inside `currentView`, which every view uses. It's a bench/screenshot flag (also read at `Apps/Mac/MacBench.swift:83,116`). Needed for benches; it belongs in the bench, not general code.
- **CVC:56, 203-207, 253-255**: `-BitSeedCollection N > 0` turns on timing logs in the text-height path and `viewDidAppear`. A bench hook inside the controller; keep, but gate it with one bench switch.
- **Pane:810-877, PropMac:445-487, PropiOS:95-98**: `-BitShow cursors|hits|propreorder|addproperty` probes and screenshot staging in production views (M5-14 checks). Deliberate; could live in extensions in a debug file.
- **CS:45-48**: `write` is `Task { try? await … }`. Every collection, schema, view and value write swallows errors (e.g. a failed `modify`). Also Pane:542 `try? await store.addRow` (nothing opens and nothing is said). CVC:345, 449, 569 `try? await trash/setCollection`. CVC:519 `try? Data.write`, after which the share sheet is shown anyway with a possibly missing file. SC:62-72 `schema(forRow:)` / `collectionRows` turn read errors into "no schema" / "no rows". Not needed this way; a failed write should at least log.
- **TblMac:220-230**: `asyncAfter(0.4)` debounce for column-resize writes. Deliberate (one write after the drag settles).
- **TblMac:287-294, 415**: double `DispatchQueue.main.async` before editing or renaming a cell, waiting for the reload that follows the commit. A deliberate workaround (comment), fragile.
- **TEd:176-182**: `asyncAfter(0.3)` to focus a field after a scroll animation. A timing guess; not needed if focusing in `scrollViewDidEndScrollingAnimation`.
- **TbliOS:119, 186, 223**: async `onEdit` / `onFieldResigning(false)` around resigning. Deliberate (M4-1: UIKit focus would reveal the title's `#`).
- **CVC:86**: tab change switches the view on the next turn so the segmented thumb animates first. Deliberate (comment).
- **CVC:218**: `DispatchQueue.main.async { revealCaret() }` after a keyboard frame change. Needed (layout first).
- **Pane:1232-1234 / CVC:1326**: hide the skeleton after `Attachments.fadeDuration` (asyncAfter on the Mac). Deliberate (§20.6 fade once, no shimmer).
- **Pane:294 / PropiOS:396**: `fixedViewId` matches either a view id or a kind raw value. Needed (the `bit-view view=` dialect accepts both); should be one function.
- **Pane:331, 320-326**: the calendar ignores `maxRows` and overrides the empty state. Deliberate (M4-9 caps rows; a calendar always shows its grid).
- **Pane:349 / CalMac:44**: `compact` for blocks (2 chips instead of 3). Deliberate (M4-9, M5-13). The iPhone always shows 2 chips (CaliOS:293).
- **PropMac:433-434, PropiOS:219-221**: "a loose page keeps an emptied property; a row clears it". Deliberate (Q-E grid shows it), but enforced in different places per platform (above).
- **PropMac:62, PropiOS:58**: registry options only for loose pages. Deliberate (M5-5).
- **PropMac:64-68 / PropiOS:59**: skip the rebuild while a field is first responder. Needed (typing).
- **Pane:1224 / CVC:1323**: Reduce Motion checks on the fade. Fine.
- **TblMac:446, 449**: key code 3 (Enter) as well as 13 for ⌘↩. Needed (keypad Enter).
- **CaliOS:191**: re-center the pager when `contentOffset.x == 0` and idle. A workaround for the first layout before the width is known.
- **Props:93**: checkbox coercion of the strings `["true","yes","1","x","✓"]`. Deliberate (M4-4).
- **M5:189**: `doneWords` (English + Korean). Deliberate (M5-2), outside this area.

## 4. Fix ideas

1. **Collection rules into BitKit (`CollectionQuery` / `CollectionView`)**, pure and testable, replacing the per-platform copies:
   - `CollectionQuery.newRowProps(view:, schema:, dated:) -> [String: PropValue]` replaces Pane:527-539 and CVC:525-534.
   - `CollectionView.resolve(_ name: String?, in views:) -> CollectionView` replaces Pane:294, PropiOS:396 and HTMLRenderer:320, with one fallback.
   - `CollectionQuery.datedList(view:, schema:, rows:, from:, limit:)` replaces PropiOS:401-407 and HTMLRenderer:455-460.
   - `CollectionView.defaults` gets stable ids (`kind.rawValue`, as `complete` already uses); drop the random-id path and the dead "save if new" branches.
   - Then add the missing tests for `apply`, `calendarDate`, `byDay` and the new functions. The `CollectionQuery` doc already claims "tested".
2. **One `MonthGrid` that owns the six weeks**: store `firstWeekday`; expose `days: [(iso: String, inMonth: Bool)]` (42), `defaultDay(today:)` (today if in month, else the 1st), and `title(locale:)`, using one Gregorian calendar for ISO math (shared with `DailyNotes`). Put `columnEdges(width:scale:) -> [CGFloat]` (CoreGraphics only) in CS or BitKit. CalMac and CaliOS keep only drawing and gestures. Removes five copies (expansion, today/1st rule, column model, weekday rotation, month title) and the Calendar.current / Gregorian split. No visual change if the formulas are kept.
3. **A `PropertyEditing` value layer in CS (shared, no UI)**:
   - `PropValue.parse(_ text:, as: PropType) -> ParseResult (.value/.clear/.invalid)` for the four commit copies.
   - `CollectionSupport.clear(def:, onLoosePage:) -> PropValue?` (typed empty vs nil) for both grids and the Mac `ValueCell`; this also fixes the Mac loose-page removal.
   - `optionList(def, value) -> [String]` plus `toggle(option, in: value, multi:) -> PropValue?` for the three option menus.
   - `metaLine(row, columns, max:)` for the four meta copies; pick one checkbox rule (show the column name, as the lists do).
   - Builders `loosePropertyMenu(page:def:value:ask:reorder:)` and `registryOptions(rows, registry)`, `suggestions(have:)`, `addProperty(named:type:page:collection:)` for PropMac/PropiOS.
   - `propertyMenu(…, includeHide: Bool)` instead of the title filter; a typed prompt kind (`.name / .options`) instead of `hasPrefix("Options")`.
   
   The grids become thin UI over these.
4. **Menu builders take what they use**: `CollectionContext {pageId, schema, views}` instead of a fake `CollectionSnapshot`, so the properties grids stop inventing snapshots. `CollectionSupport.switchView(to kind, in ctx)` replaces the three switch copies.
5. **`PipeTable` editing operations in BitKit**:
   - `insertColumn(at:)`, `removeColumn(at:)`, `insertRow(at:)`, `appendRow()`, keeping widths/types/sort in step (fixes the iPhone `types` bug).
   - `displayName(column:)` ("Column N").
   - `nextCell(displayRow:column:step:) -> (row, column, appended: Bool)`.
   - `PipeTable.toggleSort(column:)`, which `CollectionView.Sort` can mirror.
   
   TblMac, TbliOS and TEd call these.
6. **One table look**: a `TableLook` struct in Cells (rule alphas and widths, header-rule width, chevron symbol and size, padding factor per platform) used by `RulesView`, `GridContent`, `TableHeaderRow` and `TableRowCell`. Pixel values stay as they are today (the 0.75 vs 0.67 difference becomes an explicit per-platform field).
7. **Shared AppKit/UIKit helpers in one place**:
   - Move `MenuClosure` to its own file and delete `MenuAction` (`Apps/Mac/CompletionController.swift:434`).
   - Move `IconColor.platformColor` into BitTextKit (or BitKit + `PlatformColor`) and delete both `bitIcon`s.
   - Make `EdgeFade` one file with `#if` bodies.
   - Move `RulesView`, `QuietHeader*` and `HoverButton` out of `TableView+Mac.swift` into a `TableChrome+Mac.swift`.
   - Merge `DatePickerController`/`DateSheet` ISO conversion into `DailyNotes` (Gregorian), applying `JournalSettings.firstWeekday` consistently through `CollectionSupport.firstWeekday` on both platforms.
8. **iPhone cell ownership**: give `TableRowCell`/`TableHeaderRow` a small owner protocol (the Mac's `ValueCellOwner` shape: `set`, `addOption`, `ask`, `pickDate`, `open`, `headerMenu`). Fix `toggle`/`pickDate` to use the control's column index (store the column index on each view, as `PropiOS` does with `tag`).
9. **Bench and screenshot flags out of general code**: `CollectionSupport.currentView` takes an optional override that `MacBench` (and the iPhone screenshot path) passes, instead of reading `-BitCollectionKind`. Move the `-BitShow` probes into `#if DEBUG` / an `OverlayChecks` extension file.
10. **Errors**: `CollectionSupport.write` and the `try?` writes log failures (one place) instead of dropping them; the CSV export checks its write before presenting.

## 5. Comments

Roughly **35–45** comments only restate the code, out of a heavily commented area. Most comments here explain decisions ("your note", PLAN rows) and should stay. Representative restating ones:
- `Packages/BitKit/Sources/BitKit/Store/Store+Collections.swift:11`: "Sets (or with nil removes) one property of a page."
- `Packages/BitTextKit/Sources/BitTextKit/CollectionSupport.swift:50`: "Saves one view (replacing it by id, or adding it)."
- `Packages/BitTextKit/Sources/BitTextKit/TableView+Mac.swift:183`: "Writes the table back to the text."
- `Packages/BitTextKit/Sources/BitTextKit/CalendarGrid+Mac.swift:86`: "A column's leading edge, on a whole pixel."
- `Apps/iOS/TableEditor.swift:201`: "Return moves to the next field, like a form."

Stale or wrong comments, to fix rather than count:
- CVC:5-14 still describes three views, the text as "tap to edit" and a bottom-toolbar switcher (pre-M5-12).
- Props:169 "table, list or gallery" (no calendar).
- Props:273 "(pure; tested)", but no test exists.
- TbliOS:5 "a read-only grid" (it edits in place).
- PropMac:492 describes select options, not what `set` does.
- CVC:505 `headerContent`.
- CVC:728-729 "a crossfade".

## 6. Tests

No test files are in this area. Coverage gap: nothing tests `CollectionQuery.apply` (filters, sort with empties last, select option order), `calendarDate`, `byDay`, `MonthGrid` (lead, `adding`, `containing`), `CollectionView.complete` or `PropValue.coerced` directly. Only `PipeTable` (ParserTests:145-176) and the store paths (M5Tests registry/order, EngineTests/StoreTests collections) are covered. Fix ideas 1, 2, 3 and 5 should come with tests for the moved pure functions.
