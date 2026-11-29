# 5 — Journal stream, Tasks, page footer, page children, date labels, task rows

Read completely: Apps/Mac/{JournalViewController,TasksViewController,EditorViewController}.swift, Apps/iOS/{JournalViewController,
TasksViewController,PageChildrenView,EditorViewController,BitLook}.swift, Packages/BitKit/Sources/BitKit/Store/{Store+M5,DailyNotes}.swift,
Markdown/Recurrence.swift, EditCommands.toggleTask (EditCommands.swift:196-232), Store.toggleTask / observeBacklinks / observeAgenda / agenda /
isDone (Store.swift:255-262, 612-690), M5Tests.swift, the agenda parts of StoreTests.swift. PLAN §15f rows M5-1…M5-17 checked.

## 1. Map

**Packages/BitKit/Sources/BitKit/Store/Store+M5.swift** (461 lines) — M5 store queries + models.
- `public struct JournalDay { iso; pageId: String?; isBlank }` — used by both JournalViewControllers, IOSBench.
- `public struct TaskGroups { enum Group { overdue, today, upcoming, noDate; title }; subscript(Group); count; isEmpty }` — both TasksVCs, Mac Sidebar (`overdue.count + today.count`). `count`/`isEmpty` unused anywhere.
- `Store.journal(today:db:)` (static) + `afterTitle(_:)`; `observeJournal(_:) -> StoreObservation`; `journalSizes() -> [String:(chars,lines)]` (Mac only, height estimates); `journalDays(today:)` (IOSBench, AppServices seed check, tests).
- `Store.openTasks(today:db:)`, `datedRows(_:)`, `doneWords`, `canMarkDone(_:)`, `summaryColumns(_:)`; `observeTasks(_:)`; `taskGroups(today:)` (tests only); `setRowDone(_ id:, _ done:)` (Mac Tasks, iOS Tasks, Mac footer). `TaskGroups.add(_:today:)` (internal).
- Also property registry/order, `Mention` + `unlinkedMentions(of:limit:)` / `mentions` / `boundaryOK` / `linkMention(_:to:)` (both footers), `MonthGrid`, `CollectionQuery.calendarDate/byDay` (other areas).

**Packages/BitKit/Sources/BitKit/Store/DailyNotes.swift** — `DailyNotes.isoDate(_:calendar:)`, `date(fromISO:calendar:)`, `today()`, `adding(days:to:)`, `title(for:)` ("Saturday, November 29", DateFormatter "EEEEMMMMd"), `shortLabel(for:)` ("Sat, Nov 29", "EEEMMMd"), `defaultTemplate`, `body(for:template:)`. Used everywhere (Apps, BitTextKit calendar, Recurrence, EditCommands, Seed). `DateQuery.suggestions(for:…)` for `@` completion (BitTextKit completion).

**Packages/BitKit/Sources/BitKit/Markdown/Recurrence.swift** — `Recurrence.parse(after:) -> (Recurrence, length)?`, `next(after:today:calendar:)`, `label`. Used by EditCommands.repeatingDate/toggleTask, PageText index (repeats text), tests.

**EditCommands.toggleTask** (EditCommands.swift:200, 227) — `toggleTask(text:document:line:today:) -> TextEdit?` (BitTextView+Mac:773, +iOS:825: the editor's own checkbox click) and `toggleTask(in:line:today:) -> String?` (Store.toggleTask, tests). One path for repeat-advance (M5-1). `Store.toggleTask(_ id:, line:)` (Store.swift:256) is called by Mac Tasks:154, iOS Tasks:176, Mac footer:681, iOS footer:753.

**Store.swift (footer-related)** — `observeBacklinks(_:date:_:)` (both editors), `observeAgenda(_:_:)` (both editors' footers, Mac Sidebar:107, iOS Library:86), `static agenda(_:today:db:)`, `static isDone(_:schema:)`; private generic `observe(_:onChange:)` (612).

**Apps/Mac/JournalViewController.swift** (427) — the Mac stream, a view-based NSTableView. `JournalViewController { onOpenPage, onOpenDate; enum Row { day(JournalDay), gap([String]) }; start(); stop(); saveNow(); reveal(_ iso:); scroll(toKey:offset:); focus(_:); open(_:); cell(_:measured:) }`. Used by ContentController:14 (start/stop/saveNow), MainWindowController:77-78,172 (`reveal`), MacBench:126-157 (reads `rows`, `table`, `scrollView`). `JournalGapCell` (label, NSMenu of ≤31 days + "Go to Date…" → `MainWindowController.goToDate(_:)` via responder chain), `JournalTableView`, `JournalDayCell` (BitTextView `.mac`, `ownsUndo`, CompletionController, hover Open button, `PageSession(touchRecent:false)`).

**Apps/iOS/JournalViewController.swift** (725) — the iPhone stream, diffable UICollectionView. `JournalViewController { Item { day(String), gap(newer:older:) }; static days(between:and:); goTo(_ iso:); openPage; openDay; scrollToDay; indexPath(of:); revealCaret(animated:); dayTextChanged(_:); wire(_ tv:); onFirstLayout (bench); created (unused); scrollView (bench) }` + its own completion/formatting-bar host. Pushed by LibraryViewController:432, IOSBench:317. `JournalCollectionView` (gates scrollRectToVisible), `JournalDayCell` (BitTextView `.iPhone`, titleScale 22/17, per-page font, title button + chevron), `JournalGapCell` (+ `static shortName/longName`), `DayPickerSheet` (FittingSheet, firstWeekday from JournalSettings).

**Apps/Mac/TasksViewController.swift** (301) — `TasksViewController { onOpenPage; start(); stop() }` (ContentController:15, MainWindowController:79), `TaskHeaderCell`, `TaskCell`, `enum TaskColumn { maxWidth 720; add(to:) }`, `enum TaskDates { static label(_ iso:) }` (Mac-only, only here).

**Apps/iOS/TasksViewController.swift** (205) — `TasksViewController` (UICollectionViewController, insetGrouped list), pushed from LibraryViewController:438. Uses `BitLook.dueWords`, `BitLook.taskBox`, `PageRouter.controller(for:)` + `EditorViewController.startLine`.

**Apps/iOS/PageChildrenView.swift** (218) — `extension PageTree { node(_:) }`, `PageChildrenListView(pageId:) { host; onOpen; onNewPage; onHeightChange; isEmpty; fittingHeight; update(_ tree:) }` (iOS Editor:29,60-72,364,404-410), `OutlineRowView` (UIControl; only here).

**Apps/Mac/EditorViewController.swift — footer parts** — `observeFooter(_:)` (238-285: backlinks, agenda filtered to other pages, mentions scanned detached, rescanned on title change or after Link), `loadDetached` (bench), `EditorDocumentView.layoutContents` (footer frame), `PageFooterView { onOpenPage; onLinkMention; isEmpty; fittingHeight(width:); update(backlinks:agenda:mentions:isDaily:); static highlighted(_:_:) }` (480-683), checkbox ids encode `"pageId\nline"`.

**Apps/iOS/EditorViewController.swift — footer parts** — `observeFooter(_:)` (340-375: backlinks, agenda, mentions via `observeSummaries` + 1 s debounce timer, also feeds `subpages`), `scheduleMentions`, `refreshMentions`, `layoutFooter` (396-415: subpages then footer inside the text view's bottom inset), `startLine` caret placement (186-201), `PageFooterView { update(backlinks:agenda:mentions:); agendaRow; sourceButton; mentionRow; header }` (676-830).

**Apps/iOS/BitLook.swift** — `BitLook.taskBox(checked:size:)` (iOS Tasks, iOS footer), `BitLook.dueWords(_:today:)` (iOS Tasks:93, iOS footer:741), `bodySize/bulletSlot/textMargin` (PageChildrenView, journal cells), `BulletDotView`.

Launch flags / bench / snapshot hooks in the area: `-BitSeedJournal N` (AppServices.swift:54-56 → `Store.seedJournal`), `-BitBench journal` (MacBench:126 reads `journal.rows/table/scrollView`; IOSBench:305-330 uses `onFirstLayout`, `scrollView`, `journalDays()`), iOS Editor reads `LaunchOptions.current.font/exportPDF/bench` in every editor's viewDidLoad (145-160) with a 600 ms sleep before the bench; Mac `EditorViewController.loadDetached` + `placeCaret(after:)` are bench/screenshot-only.

## 2. Problems

Date-in-words / date labels
- Apps/Mac/TasksViewController.swift:281 — `TaskDates.label` and Apps/iOS/BitLook.swift:59 `BitLook.dueWords` are the same rule (Today/Tomorrow/Yesterday, weekday within +6 days, "Dec 24", year when not this year); Mac uses `DateFormatter` templates "EEEE"/"MMMd"/"yMMMd" (a new formatter per cell configure), iOS uses FormatStyle `.weekday(.wide)` / `.month(.abbreviated).day()` / `+ .year()`; the weekday window is written `iso < today+7` vs `iso <= today+6`. [hidden]
- Apps/Mac/EditorViewController.swift:552 — the Mac footer shows an overdue task as raw `"due 2026-11-28"`, while Apps/iOS/EditorViewController.swift:739-743 shows `"due yesterday"` / `"due Nov 3"` via `dueWords`; the two footers drifted (commit 009dc53 fixed only iOS). [hidden]
- Apps/iOS/EditorViewController.swift:742 — the caller lowercases by string-matching `["Today","Tomorrow","Yesterday"]` against `dueWords`' output, so it depends on `dueWords` returning exactly those English words; inside an overdue branch only "Yesterday" can occur, so "Today"/"Tomorrow" are dead. [hidden] [surplus]
- Apps/iOS/JournalViewController.swift:631 `JournalGapCell.shortName` vs Packages/BitKit/Sources/BitKit/Store/DailyNotes.swift:38 `DailyNotes.shortLabel` (used by the Mac gap cell, Apps/Mac/JournalViewController.swift:267) — same "Sat, Nov 29" label; the iPhone adds the year for another year, the Mac doesn't. [hidden]
- Apps/iOS/JournalViewController.swift:638 `JournalGapCell.longName` duplicates `DailyNotes.title(for:)` (DailyNotes.swift:28; used by Mac gap menu Apps/Mac/JournalViewController.swift:271,295) via a different API (FormatStyle vs DateFormatter "EEEEMMMMd"); the same format also appears in Apps/iOS/CollectionCalendar.swift:124 and Apps/iOS/LibraryViewController.swift:227. [hidden]
- Apps/Mac/JournalViewController.swift:267 and Apps/iOS/JournalViewController.swift:617 — the gap label `"\(n) days"` / single-day label rule is written twice; tooltip "Write in …" (Mac:271) vs accessibility "Write on …" (iOS:618,621). [hidden]
- Month title written twice: Packages/BitTextKit/Sources/BitTextKit/CollectionPane+Mac.swift:356 (`"MMMMy"` DateFormatter) and Apps/iOS/CollectionCalendar.swift:131 (FormatStyle month wide + year). [hidden] (outside area, noticed)
- ISO ⇄ Date conversion has four implementations with different calendar assumptions: DailyNotes.isoDate/date(fromISO:) (Calendar.current), Apps/iOS/CollectionViewController.swift:1401 `DateSheet.formatter` and Packages/BitTextKit/Sources/BitTextKit/CollectionPane+Mac.swift:1097 `formatter` (identical POSIX + Gregorian copies), Packages/BitKit/Sources/BitKit/Render/TypstRenderer.swift:471 (inline Gregorian), plus `String(format: "%04d-%02d-%02d")` in Store+M5.swift:429 and CalendarGrid+Mac.swift:76; on a non-Gregorian system calendar `DailyNotes.today()` would not match the Gregorian ones. [hidden]

Overdue colouring and grouping
- The "overdue" predicate exists in five places: Store+M5.swift:231 (`TaskGroups.add`), Apps/Mac/TasksViewController.swift:104-108 (`group(of:)`, a copy of `TaskGroups.add`), Apps/iOS/TasksViewController.swift:92 (`due < today && !checked`), Apps/Mac/EditorViewController.swift:523 and Apps/iOS/EditorViewController.swift:733 (both `(task.due ?? "9999") < DailyNotes.today() && !task.checked`, sentinel included). [hidden]
- The "Overdue header in red" rule is in Apps/Mac/TasksViewController.swift:190 and Apps/iOS/TasksViewController.swift:73. [hidden] (platform rendering, but the decision is one)
- "A row that can't be marked done never goes overdue" (M5-2) is coded twice: Store+M5.swift:159 (`openTasks`) and Store.swift:677 (`agenda`). [hidden]
- "Done-like select option" is detected three times: Store+M5.swift:193 (`canMarkDone`), Store+M5.swift:219-220 (`setRowDone`, same predicate re-written plus a force-unwrap), Store.swift:685 (`isDone`). [hidden]
- Store.swift:636 and Store.swift:664 inline `PageSummary.columns.split(...).map { "p." + … }` while Store+M5.swift:196 has `summaryColumns("p")` for exactly that. [hidden] [surplus]
- Store+M5.swift:116-118 and 203-205 re-implement the private `Store.observe(_:onChange:)` (Store.swift:612-619) line for line because it is `private` to the other file. [surplus]

Checkbox / toggle paths
- "Complete this TaskItem" (`isRow ? setRowDone(id, true) : toggleTask(id, line:)`) is written four times: Apps/Mac/TasksViewController.swift:153-154, Apps/iOS/TasksViewController.swift:173-177, Apps/Mac/EditorViewController.swift:672-682 (two selectors), Apps/iOS/EditorViewController.swift:750-753; the iPhone footer opens a row instead of checking it (751), while PLAN M5-10 says the Mac footer's row checkbox "matches the iPhone". [hidden]
- Apps/Mac/EditorViewController.swift:539,679 — the footer packs `"pageId\nline"` into `NSUserInterfaceItemIdentifier` and parses it back; mentions use `tag` as an index (603, 667): two ad-hoc ways to carry a model through a control. [needless]
- TaskItem is addressed by `(pageId, line)` captured from an observation (PageModels.swift:126-138); every toggle path (above) and iOS `startLine` (Apps/iOS/EditorViewController.swift:186-201, its own `\n` scan) assume the task index's line numbers equal `MarkdownDocument.lines` indices and that the body hasn't changed since; nothing ties those together. [hidden]

"A checked item stays a moment, then leaves"
- Apps/Mac/TasksViewController.swift:146-159 (`lingering`, `Task.sleep(1.2 s)`) and Apps/iOS/TasksViewController.swift:162-182 (`leaving`, `asyncAfter(1.0 s)`) implement the same linger with different durations, different models (Mac: id → item, re-grouped by `group(of:)` and appended at the end of its group; iOS: id → (item, group, original index), re-inserted in place) and different repeat handling (Mac: repeating tasks don't linger; iOS: they do). [hidden]
- Apps/iOS/TasksViewController.swift:131-141 — the comments say a repeating task "doesn't stay twice" and line 140 says it drops the checked copy, but `Item` includes the group, so a repeating task moving Today → Upcoming shows in both sections, both drawn checked (`leaving[id] != nil`, line 67), for 1 s; line 141 drops nothing. [hidden] (likely bug; Mac avoids it by not lingering repeats)
- Apps/Mac/TasksViewController.swift:249 — for a row, `item.page.displayTitle == item.text` is always true (Store+M5.swift:180-182 builds both from `row.displayTitle`), so the second detail component is dead. [surplus]
- Repeat tooltip text `repeats.prefix(1).capitalized + dropFirst()` at Apps/Mac/TasksViewController.swift:252 and Apps/Mac/EditorViewController.swift:547; iOS `"Repeats \(repeats)"` at Apps/iOS/TasksViewController.swift:115 and Apps/iOS/EditorViewController.swift:762; the `arrow.clockwise` symbol chosen in four places. [hidden]

Journal day models and the gap marker
- The skipped-days walk (`adding(days:-1)` loop capped at 4000) is in Apps/Mac/JournalViewController.swift:110-115 (eager, every rebuild) and Apps/iOS/JournalViewController.swift:172-180 (`days(between:and:)`, lazy in the cell). [hidden]
- The "shown" rule (not blank, or today, or opened here) is in Apps/Mac/JournalViewController.swift:105 and Apps/iOS/JournalViewController.swift:183-185. [hidden]
- The 31-day menu limit is in Apps/Mac/JournalViewController.swift:294,300 and Apps/iOS/JournalViewController.swift:605,619 (past it: Mac lists the first 31 then an unbounded "Go to Date…"; iOS opens a picker bounded to the gap). [hidden]
- The "no rule above a gap" rule is in Apps/Mac/JournalViewController.swift:180 and Apps/iOS/JournalViewController.swift:154 (+ the before-gap diff at 220-229). [hidden]
- "Today always has a note" is enforced twice: Store+M5.swift:99-102 inserts a placeholder day, and both controllers create the page (Apps/Mac/JournalViewController.swift:70; Apps/iOS/JournalViewController.swift:93,101). [hidden]
- Blank-day placeholder text differs: Mac loads `"# \(title)\n"` (Apps/Mac/JournalViewController.swift:374, and leaves it editable), iOS loads `DailyNotes.body(for:template:nil)` = `"# title\n\n"` and sets `isEditable = false` (Apps/iOS/JournalViewController.swift:510-511). [hidden]
- Store+M5.swift:107 `afterTitle` and DailyNotes.swift:53 (`body(for:template:)`) both define "everything after the template's first line"; `isBlank` (Store+M5.swift:97) is only correct while `body()` keeps that shape. [hidden]
- Store+M5.swift:91-93 and 125-126 repeat the `kind = 'daily' AND trashedAt IS NULL AND dailyDate IS NOT NULL` predicate. [hidden]
- A date link inside a journal day opens the day as a page on the Mac (Apps/Mac/JournalViewController.swift:361 → MainWindowController.openDay) but scrolls to it in the stream on iPhone (Apps/iOS/JournalViewController.swift:277,394); the iPhone journal applies each day's page font (524-531), the Mac journal doesn't. [hidden] (behaviour split nobody chose in PLAN)
- Apps/Mac/JournalViewController.swift:142,278 and the text inset at 339 — the column math `width - 48` is twice-coded and tied to the 24 pt inset; `estimate()` constants 58/27/7.5 (148, 143) silently follow the Mac theme's title and line heights. [hidden]
- Apps/Mac/TasksViewController.swift:260-262 — `TaskColumn.maxWidth = 720` is documented as "the editor's width" but the standard column is 680 (EditorTheme.swift:15). [hidden]
- Per-day undo: `ownsUndo = true` at Apps/Mac/JournalViewController.swift:340 and Apps/iOS/JournalViewController.swift:462 relies on `load()` clearing the cell's own manager (BitTextView+Mac.swift:174, +iOS.swift:137); the `ownsUndo` property itself is a 3-line copy in BitTextView+Mac.swift:17-21 and BitTextView+iOS.swift:27-31. Undo is per cell, so a day scrolled off and back starts with empty history. [hidden] (behaviour per M5-17; the copy is the problem)

Day change
- Store observations bake `DailyNotes.today()` into the fetch (Store+M5.swift:116, 203; Store.swift:654), which only re-runs on a database change; each screen must know to re-subscribe on `.NSCalendarDayChanged`: iOS Tasks (Apps/iOS/TasksViewController.swift:45), iOS Journal (Apps/iOS/JournalViewController.swift:97), iOS Library:57, Mac Sidebar:90 do; Mac Journal, Mac Tasks and both editors' "Due today" footers don't. [hidden]
- Apps/iOS/TasksViewController.swift:40-44 and 48-52 — the observation closure is copied verbatim for the day-change re-subscribe; same in Apps/iOS/JournalViewController.swift:91/100 and 93/101. [surplus]

Footer
- `observeFooter` is the same assembly on both platforms (Apps/Mac/EditorViewController.swift:238-285, Apps/iOS/EditorViewController.swift:340-394): backlinks, agenda `tasks.filter { $0.page.id != page.id }` (Mac:281, iOS:371), "not daily, not template" mention gate (Mac:267, iOS:356), detached `unlinkedMentions` scan (Mac:255, iOS:389); but the rescan triggers differ (Mac: title change + after Link; iOS: any summary change, 1 s debounce) and Link differs (Mac: disable button, write, rescan; iOS: remove optimistically, write). [hidden]
- `PageFooterView.update` content rules duplicated across Apps/Mac/EditorViewController.swift:513-620 and Apps/iOS/EditorViewController.swift:700-726: "Due today" + "\(done) of \(n)", "Linked from 1 page / N pages", backlinks prefix(30), mention highlight by case-insensitive search (Mac `highlighted` 656-664, iOS 794-800; both re-search `m.text` in the trimmed context, so a repeated name highlights its first occurrence, not the mention); mentions prefix(20) on Mac vs prefix(30) on iOS. [hidden]
- Apps/Mac/EditorViewController.swift:513 — `update(…, isDaily:)` never reads `isDaily`; callers at 115 and 245 compute it for nothing. [surplus]
- Apps/iOS/EditorViewController.swift:363-366 — the subpages list is fed from the unlinked-mentions branch (`observeSummaries` → `subpages.update` + `scheduleMentions`), so the two features share one observation and one gate; subpages would stop updating if the mentions gate changed. [needless]
- Apps/iOS/EditorViewController.swift:29 — `PageChildrenListView(pageId: pageId ?? "")` builds with an empty-string sentinel id; guarded by `pageId != nil` at 59, 404, 408. [special]

Page children
- Apps/iOS/PageChildrenView.swift:4-12 — `PageTree.node(_:)` is the nested `find` already inside `PageTree.childCount(of:)` (Apps/Shared/AppServices.swift:143-146); line 75 then re-derives `childCount(of:)` (`collection ? childCount : node.children.count`), which is what `childCount(of:)` returns anyway; each row does an O(n) tree search per rebuild. [surplus]

iOS journal ↔ iOS editor copies (in my files; editing host, not footer)
- Apps/iOS/JournalViewController.swift:310-348 (`configureBar`, `setBarVisible`) copy Apps/iOS/EditorViewController.swift:82-103,166-176; 350-387 (`completionChanged`, `completionCommand`, `accept`) copy Editor 450-489 minus image/collection slash commands and `parentId`; 391-415 (`wire`: QuickLook via `PreviewSource` + associated object, table editor sheet, `makeEmbed`) copy Editor 112-134. [hidden]
- Apps/Mac/JournalViewController.swift:359-363 copy Apps/Mac/EditorViewController.swift:65-72 callbacks (openAttachment differs deliberately: opens the day). [hidden]
- Apps/iOS/JournalViewController.swift:668-725 `DayPickerSheet` and Apps/iOS/CollectionViewController.swift:1385-1437 `DateSheet`: two inline-UIDatePicker FittingSheets with the same height-fitting code; only DayPickerSheet sets `JournalSettings.firstWeekday`. [hidden]

Dead code
- Apps/iOS/JournalViewController.swift:48 `created` — never read. [surplus]
- Store+M5.swift:53-54 `TaskGroups.count` / `isEmpty` — no users. [surplus]
- Store+M5.swift:208 `taskGroups(today:)` — tests only (fine as a test seam; note it). [surplus]

## 3. Special cases

- Apps/Mac/TasksViewController.swift:155 `Task.sleep(1.2 s)` / Apps/iOS/TasksViewController.swift:178 `asyncAfter(1.0)` — the linger; wanted (iOS header doc: "so a tap isn't jarring"), but no PLAN row fixes the duration, and the two differ.
- Apps/Mac/TasksViewController.swift:150 `if item.repeats == nil` — repeats skip the linger on Mac only; needed to avoid the double row the iOS side shows.
- Apps/iOS/JournalViewController.swift:294 `DispatchQueue.main.async` before revealing the caret — waits for self-sizing; needed (comment says so).
- Apps/iOS/JournalViewController.swift:423-440 `JournalCollectionView.scrollRectToVisible` gate — deliberate workaround for UIKit forwarding a non-scrolling text view's reveal requests; keep.
- Apps/iOS/JournalViewController.swift:36-37 lazy `FormattingBar` + `barReady` flag — deliberate (230 ms first-use cost noted).
- Apps/Mac/JournalViewController.swift:112 / Apps/iOS/JournalViewController.swift:175 cap `4000` days; Store `Recurrence.next` guard `10_000` (Recurrence.swift:123) — loop guards; harmless.
- `31` days menu limit (Mac:294,300; iOS:605,619) — M5-8 ("past a month"); deliberate.
- Store+M5.swift:159 / Store.swift:677 `!canBeDone && due < today` — M5-2, deliberate.
- Apps/Mac/EditorViewController.swift:523, Apps/iOS/EditorViewController.swift:733 `"9999"` sentinel for a missing due — not needed (`due.map { $0 < today } ?? false`).
- Apps/iOS/EditorViewController.swift:742 string-matched lowercasing — see Problems; only "Yesterday" reachable.
- Apps/iOS/EditorViewController.swift:379 1 s mention-rescan debounce — needed because the trigger is every summary change; the Mac avoids it by a narrower trigger.
- Swallowed errors: `try? await App.store.toggleTask / setRowDone` (Mac Tasks:153-154, iOS Tasks:174,176, Mac footer:675,681, iOS footer:753), `try? await dailyPage` (Mac Journal:70,91; iOS Journal:93,101,261), `try? await linkMention` (Mac:263, iOS:361), `journalSizes` `try? … ?? []` (Store+M5.swift:123), `taskGroups`/`journalDays` `?? empty`. A failed toggle in Tasks still lingers and then the item reappears with no message; the rest are tolerable.
- Store+M5.swift:220 force-unwrap `doneOption!` after re-testing the same predicate — safe today, fragile if the two predicates diverge.
- iOS editor launch flags inside every editor (Apps/iOS/EditorViewController.swift:145-160: `LaunchOptions.font`, `exportPDF`, `bench` + a 600 ms sleep) — bench/PDF hooks deep in general code; belong in the app delegate / bench entry.
- Mac `EditorViewController.loadDetached` (110-119) and `placeCaret(after:selectingThrough:)` (412-424) — bench/screenshot hooks; MacBench also reads `JournalViewController.rows/table` (private(set) exposure for the bench).
- `-BitSeedJournal` (AppServices.swift:54) — seed flag, fine where it is.

## 4. Fix ideas

1. **One date-words module in BitKit** (pure Foundation, testable), e.g. `DayWords` next to `DailyNotes`: `due(_ iso, today, locale)` (the Tasks / footer label), `dueInline` (the lower-case mid-line form used after "due "), `gap(_ skipped: [String])` ("3 days" / the day's short name), `shortLabel(includingOtherYear:)`, `title`. Replaces `TaskDates.label` (Mac), `BitLook.dueWords` (iOS), `JournalGapCell.shortName/longName` (iOS), the caller-side lowercasing, and the duplicate "N days" strings. Pick one engine (cached DateFormatter templates or FormatStyle) after a test proves both produce the same output for en/ko, so nothing changes visually. Decision for the user: whether the Mac footer's raw `due 2026-11-28` and the Mac gap label's missing year should adopt the iPhone wording (that is a visible change, so not part of a pure refactor).
2. **Task semantics on the model**: `TaskGroups.Group.init(due: String?, today:)`, `TaskItem.isOverdue(today:)`, `TaskItem.repeatsLabel`, and one `Store.complete(_ item: TaskItem)` (row → setRowDone, line → toggleTask). That removes Mac `group(of:)`, the four completion branches, both footers' `"9999"` checks and the repeat-label copies. In the store, one `doneOption(in schema)` helper shared by `canMarkDone`, `setRowDone`, `isDone`, one "row can be late" helper shared by `openTasks` and `agenda`, `summaryColumns("p")` in Store.swift, and the generic `observe` made internal so Store+M5 uses it.
3. **One linger model in Apps/Shared** (`LingeringTasks`: entries keyed by id with group and index, one duration constant, `apply(to: TaskGroups) -> [(Group, [TaskItem])]`, repeat handling decided once). Both Tasks views render its output. Keeping behavior identical needs care: the Mac currently appends a lingering item at the end of its group and lingers 1.2 s; the iPhone keeps its index and lingers 1.0 s. Either keep a per-platform parameter or let the user pick one. This also fixes the iPhone's double row for a repeating task.
4. **One journal stream model** (BitKit or Apps/Shared, pure): input `[JournalDay]`, today, opened-set; output `[Item]` with `.day(iso)` / `.gap(newer:older:)`, plus `skipped(newer:older:)`, `menuLimit = 31`, `ruleAbove(index)`, and the placeholder text for a day without a page. Both controllers keep their own table/collection code. The Mac `Row.gap([String])` becomes lazy like the iPhone's, so a rebuild stops computing every skipped day. `afterTitle` and `DailyNotes.body` share one "template rest" function so `isBlank` can't drift.
5. **Page footer model in Apps/Shared**: a `PageFooterModel(page:)` that owns the backlinks, agenda and mentions observations, the "not this page" agenda filter, the mention gate and rescan policy, and Link. It publishes a `FooterContent { agenda, backlinks, mentions }` value; both `PageFooterView`s only render it. The iPhone's subpages get their own `observeSummaries` and stop riding the mentions branch. Drop the unused `isDaily`. Mention highlighting can come from a `Mention.contextRange` computed in BitKit, not re-searched in two views. Keep the per-platform limits (20 vs 30) as explicit constants or ask the user.
6. **Day rollover in one place**: either the Store observations for journal, tasks and agenda also re-run on `.NSCalendarDayChanged` (a `today`-aware `observe` variant), or an Apps/Shared `DayClock` that controllers subscribe to once. That removes four ad-hoc re-subscriptions and covers the Mac Journal, Mac Tasks and both footers, which miss it today.
7. **iPhone editing host**: extract the formatting-bar host, completion handling and text-view callback wiring shared by `EditorViewController` and `JournalViewController` (the iPhone counterpart of the Mac's `CompletionController`), parameterized by "attachments allowed" and "parent for new pages". Merge `DayPickerSheet` and `DateSheet` into one date sheet with optional bounds, Today/Clear buttons and firstWeekday.
8. **PageTree**: move `node(_:)` into `PageTree` in Apps/Shared (backed by a dictionary built in `init`, which also speeds up `childCount(of:)`); `PageChildrenListView` then calls only `childCount(of:)`.
9. **ISO dates**: one ISO formatter in BitKit (`DailyNotes.isoDate/date(fromISO:)`) used by DateSheet, the Mac collection pane, TypstRenderer, MonthGrid and CalendarGrid. To keep behavior identical, keep the Gregorian calendar where those copies force it today. Whether `today()` should also be Gregorian is a behavior question for the user.
10. Move `ownsUndo` into the shared BitTextView part, if BitTextKit has one (the +Mac/+iOS copies are identical).

## 5. Comments

About 20–25 comments in the area only restate the code; most others explain decisions or workarounds and should stay. Examples:
- Packages/BitKit/Sources/BitKit/Store/Store+M5.swift:106 "The text after the first line, trimmed."
- Packages/BitKit/Sources/BitKit/Store/Store+M5.swift:12 "The daily page, if that day has one."
- Apps/iOS/JournalViewController.swift:171 "The days strictly between two ISO days, newest first."
- Apps/iOS/PageChildrenView.swift:188 "The last row: New Page, a plus where the dot goes."
- Apps/iOS/EditorViewController.swift:834 "Quick Look's data source for one file."
Misleading rather than redundant: Apps/iOS/TasksViewController.swift:131-132 and 140 (claims a repeating task doesn't stay twice; see Problems), Apps/Mac/TasksViewController.swift:260 ("the editor's width": 720 ≠ 680).

## 6. Tests

M5Tests.swift
- `recurrenceWritesTheNextDate`: keep. It checks parse, next date, the toggle edit on a body and the index through public behaviour. Could be split per concern.
- `tasksAreGroupedByDate`: keep. It covers grouping, the M5-2 log rule and `setRowDone`.
- `journalListsDaysNewestFirst`: keep. It covers order, blank detection, the today placeholder and future days.
- `registryAndPropertyOrder`: keep (property area, not mine).
- `unlinkedMentionsAndLink`: keep. It is the footer's data and checks Korean particles, aliases and Link.

StoreTests.swift (agenda/toggle parts)
- `indexBacklinksAgendaAndTrash`: keep, but rewrite the agenda step. It counts rows with raw SQL on the `task` table (`SELECT count(*) FROM task WHERE due = ?`), which ties it to the index schema; asserting through `Store.agenda` / `taskGroups` would test the same thing.
- `agendaHasOverdueTasksAndDatedRows`: keep. It calls the internal static `Store.agenda` through `pool.read`, which is acceptable with `@testable`.

Missing: nothing tests the date words, gap computation, overdue predicate or linger, because they live in app targets. Moving them to BitKit (fix ideas 1–4) makes them testable.
