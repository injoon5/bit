# Untangle pass: decision log

Branch `untangle` (from `m5` at be67f54). The one question for every piece: **should these pieces change together?**
Extras chosen by you: **Comments** (remove comments that only restate the code) and **Tests** (remove tests that wouldn't catch a real bug,
fix the ones tied to internals).
Rules: behavior identical apart from the bugs listed at the end; no visual change; storage and sync formats unchanged (SQLite schema,
op field names, markdown dialect, share HTML); native only; performance must not regress.

The full problem lists with `path:line` are the seven surveys in [surveys/](../../untangle/surveys/) (read-only passes over the whole codebase at m5).
This file condenses them: first the problems, then the fixes with the problems each one solves.

## 1. Problems

**Store and sync (BitKit)**
- The synced page fields are listed in four places (`Page.syncFields`, `Page.set`, `SyncFeatures.gatedFields`, the server whitelist); the full `Page(...)` init is spelled out five times, and `recover` silently drops `props`, `schema`, `views`, `propOrder`.
- "Set body, re-derive title, bump updatedAt" is copied five times; only two copies normalize.
- Delete-a-page SQL, tombstone SQL, `meta` upsert SQL, hand-built `Tx`s (re-implementing M1-1's "HLC ticks inside the write") are copied between Store.swift and Store+Sync.swift.
- The observation boilerplate is copied four times because the generic `observe` is file-private; the `p.`-prefixed summary columns are inlined twice next to `summaryColumns(_:)`.
- Observations for agenda, journal and tasks freeze `today` in the fetch; each screen must know to re-subscribe on `.NSCalendarDayChanged` (four do, four don't: Mac Journal, Mac Tasks, both "Due today" footers).
- "A row is done / can be done" is split across `isDone`, `doneWords`/`canMarkDone` and `setRowDone`; "a log row never goes overdue" is coded twice (`openTasks`, `agenda`).
- `Store+M5.swift` is a milestone grab-bag (journal, tasks, registry, mentions, calendar grid).
- `SyncHTTPTransport.features()` returns `[]` on any failure, and the engine treats that as an M2 server: a transient `/api/health` failure at connect strips gated fields (properties, schema, views, shares, propOrder, printTemplate) from pushed ops **for good**.
- `applyRemote([], lastSeq:)` doubles as "persist lastSeq" and "reset"; `SyncSocket.swift` holds the transport protocol, features, wire types, the HTTP transport and the socket; the "401 ⇒ unauthorized" check is copied six times.
- Public API used only inside BitKit or by tests (`pool`, the outbox/ack/apply functions, blob internals); dead `SyncState.pending/enqueue`, `SyncEngine.Stats`, `isConnected`, `BlobInfo.isPDF`, `TaskGroups.count/isEmpty`.
- The test target imports GRDB without declaring it; tests call internals (`write`, `commit`, raw SQL on the `task` table).

**Markdown and renderers (BitKit)**
- The Typst and HTML renderers copy the block walk, the inline walk, the callout/footnote/rule regexes, the list-depth rule, the `bit-view` info parse (also in EditorEngine), and HTML calls into `TypstRenderer.footnotes`.
- Both renderers' `plain()` fallback re-detects inline math the parser already rejected, so "$5 and $10" stays text in the editor but becomes math in print and share pages; they detect `$$` and images by string, not by the parser's block kinds.
- Two "file, not image" extension lists (PageText, HTMLRenderer); three ISO-date shapes; Hangul ranges and the 초성 table in 3–5 places with different ranges.
- `EditCommands.repeatingDate` drops the rule length, so `PageText.index` parses it again; two `[[title|p:id]]` writers (completion escapes, `linkMention` doesn't).
- Sample titles and ids are handshakes between Seed, `-BitPage` aliases, MacBench and `-BitShow trash`; the book schema and rows are copied between Seed and Demo; tests have their own copy of `SplitMix`.
- Dead: `absoluteRuns`, `tableBlock(containingLine:)`, `taskLine`, `CompletionTrigger.query`, `TypstRenderer.render(_:font:)`, `HTMLRenderer.Options.lang`, `KoreanCheck.Issue.kind`, `includeImage`/`supportsImages`, unused Seed parameters.

**Editor (BitTextKit)**
- `BitTextView+Mac` and `BitTextView+iOS` copy ~20 blocks: stack construction and engine wiring, `ownsUndo`, width-change relayout, overlay layout (title accessory, embeds, tables), the selection shift after a replacement (five variants), block delete ranges, completion state, command dispatch (iOS lacks the forward-delete table guard), paste cleaning, attachment storing, hit tests, IME `composing`, Korean fix/ignore/learn, and two different "prose only" filters for the Korean checker.
- `EditorEngine` keeps four version/cache/byLine caches, each read through `_ = tables`-style touches; attachments ride on the math line mode packed with `"\u{1}"`; `revealedTable` paths are dead since M3-9.
- Process-wide statics (`BitLayoutFragment.bodySize`, `attachmentMaxHeight`) are overwritten by every view; the engine's container width (column width on the Mac) differs from the fragment's real width, so on a narrow Mac window reserved attachment height, decode size and click rects don't match the drawing.
- Geometry drawn in one place and imitated elsewhere: title gap 0.6, embed padding, code inset, checkbox rect (three definitions), and `Apps/iOS/BitLook` copies the editor's body size, line height, bullet slot and checkbox drawing.
- Self-tests ship in the package (`OverlayChecks`, `TableSelfTest`) and need test-only API on production types; `-BitDelayImages` is read inside `Attachments`.
- Apps reach into `textView.engine` (`storage.string`, `isComposing()`, `typingAttributes`, `updateColumnInsets` call order).
- Dead: `thumbnailPixels`, `bundledFontURLs`, `insertDateMarker`, `LineParserAccess`, `isCompleting`, `MarkdownStyler.Caches`/`let m = 0`, `MathImages` second cache.

**Collections, properties, tables (both platforms)**
- New-row defaults (M4-6), "today if in the month else the 1st", the six-week expansion of `MonthGrid` (Gregorian vs `Calendar.current`), the pixel-rounded 7-column model, weekday rotation and month title are each written on both platforms.
- Three ISO date converters with two calendar rules; three `IconColor` → color tables; `MenuAction` = `MenuClosure`; two `EdgeFade`s.
- The value-commit rules are copied four times and differ; on the Mac, clearing a checkbox, select or date **removes the property from a loose page** (the iPhone keeps it typed and empty).
- Options menus copied three times; registry suggestions and Add Property copied between the two property grids; "Hide in This View" removed by matching its title; prompts choose multiline by `hasPrefix("Options")`; grids build a fake `CollectionSnapshot` to call menu builders.
- `CollectionView.defaults` mints random view ids, so `view(kind)` and `snap.views` disagree; the "save if new" branches are dead or accidental.
- Pipe-table column insert/delete fix-ups exist on the Mac; the iPhone table editor forgets `types`, so deleting a column shifts the remaining column types.
- iPhone collection table: toggling or date-picking a cell uses the **first** checkbox/date column, not the tapped one.
- `-BitCollectionKind` is read inside `CollectionSupport.currentView`; `-BitSeedCollection` doubles as a bench switch in the iPhone collection screen.

**Journal, Tasks, footers, dates (both platforms)**
- The due-date words (Today/Tomorrow/Yesterday/weekday/short date) exist on both platforms with different engines; gap labels and the day title are re-implemented on iPhone; the Mac footer shows raw `due 2026-11-28` where the iPhone shows "due yesterday".
- The overdue predicate exists five times (two with a `"9999"` sentinel); Mac Tasks copies `TaskGroups.add`; "complete this item" (`isRow ? setRowDone : toggleTask`) is written four times.
- The linger ("a checked item stays a moment") is two models with different durations; on iPhone a repeating task shows twice for a second.
- The journal "shown" rule, the skipped-days walk, the 31-day menu limit, the "no rule above a gap" rule and the blank-day placeholder are each written on both platforms.
- The page footer (backlinks, agenda without this page, mention gate, detached mention scan) is assembled on both platforms with different rescan policies; `isDaily` is passed and never read; iPhone subpages ride the mentions observation.

**App shells, launch and shared code**
- About 30 launch flags: 8 go through `LaunchOptions`, the rest are `UserDefaults` reads scattered through general code (AppServices, SyncController, ShareService, PDFRendering, Library, Collection screen, MainWindowController, CollectionSupport, Attachments); `-BitDatabase` is parsed twice, differently.
- `runLaunchTasks` decides valid flag combinations by statement order; `-BitShow` is parsed four times; screenshot hooks and self-tests live in `MainWindowController`, `EditorViewController` and AppDelegate; the iPhone bench and PDF export start from **every** editor's `viewDidLoad`; Mac starts sync while benchmarking, iPhone doesn't.
- `PDFRendering.installMathRenderer()` also installs attachments and `CollectionSupport.store`/`firstWeekday` (the name hides it, and it runs after window restoration on the Mac).
- Place ids `":journal"`/`":tasks"` are string literals in four files.
- Completion accept is copied four times (Mac controller, iPhone editor, journal, collection screen); the copies in the iPhone journal and collection screen skip the /image and /collection pickers; the Mac journal's `[[` completion finds the page through `MainWindowController` (nil in the journal), so it offers the day itself and gives "Create" no parent.
- iPhone text-view wiring (embeds, Quick Look, table editor, attachments) and the formatting-bar host are copied between editor, journal and collection screen; the collection screen sets no `openAttachment`.
- Bench scaffolding (`FrameDriver`, `LongText`, rounding, scroll sweeps) is copied per app; MacBench reaches into `JournalViewController.table/rows`.
- `⌘Q` / resign-active save only the page editor, not a journal day's pending save.
- Search ranking, path labels, width labels, share-mode titles, "30 days" trash retention, print "remember template" and Revert To limits are copied between apps.

## 2. Fixes, with the problems each solves

**F1. One `LaunchOptions` with every flag, and launch hooks in one file per app.** A nonisolated value parsed once (store path,
sync, seed, demo, share, show, snapshot, bench, query, template, delays). `Apps/Mac/LaunchHooks.swift` and `Apps/iOS/LaunchHooks.swift`
own every screenshot, self-test, export and bench entry, with the valid combinations decided in one `switch`; production controllers
keep no test entry points. Shared bench scaffolding in `Apps/Shared/Bench.swift`. One rule for both apps: no sync while benchmarking.
- Launch flags read through `UserDefaults` in general code; `-BitDatabase` parsed twice.
- `runLaunchTasks` order-dependent; `-BitShow` parsed four times; screenshot hooks in MainWindowController/EditorViewController.
- iPhone bench and PDF export start from every editor's `viewDidLoad`; Mac starts sync while benchmarking.
- `-BitCollectionKind` read inside `CollectionSupport`; `-BitSeedCollection` as a bench switch; `-BitDelayImages` read in `Attachments`.
- `OverlayChecks`, `TableSelfTest` shipped in BitTextKit with test-only API on production types (they move to the Mac app's launch hooks).
- Bench scaffolding copied per app; MacBench reaching into journal internals.
- Sample titles/ids as handshakes between Seed, `-BitPage`, MacBench and `-BitShow` (named constants in `SampleDocuments`).

**F2. `AppSetup.install()`: one explicit install of the process hooks** (attachments, math images, collection store and week start),
called first thing by both apps (before Mac window restoration).
- `installMathRenderer()` secretly installing attachments and collection hooks; `CollectionSupport.store` set in an attachments file.

**F3. A `Place` type** (`page(id)`, `journal`, `tasks`, with the `:journal` string codec) in Apps/Shared, used by the Mac window history,
restoration, sidebar, content controller, `App.launchPage` and the iPhone Library.
- `":journal"`/`":tasks"` string literals and prefix parsing in four files.

**F4. Store: one page-field table and one write vocabulary.** `Page` gets `setBody(_:now:)` (body + title + updatedAt, normalized) and a
single full initializer used everywhere (so `recover` keeps properties); store-internal helpers for page row deletion, tombstones, `meta`
and `Tx` creation; the generic observation helper becomes internal and gains a day-aware variant that re-runs on `.NSCalendarDayChanged`.
Sync-only API becomes internal; dead sync state goes. Formats unchanged (golden assertions on op payloads in tests).
- Synced field list in four places; five `Page(...)` inits; `recover` dropping properties.
- "Set body, re-derive title" copied five times; copied SQL; hand-built `Tx`s.
- Observation boilerplate copied; `today` frozen in observations and re-subscription in each screen (Mac Journal, Mac Tasks and both footers never rolled over).
- Public surface used only inside BitKit; dead `SyncState.pending`, `Stats`, `isConnected`, `isPDF`.

**F5. Store split by feature, with the task and journal rules on the model.** `Store+Tasks` (agenda, open tasks, dated rows, one
`doneOption`/`canMarkDone`/`isDone`, one "may be late" rule, `TaskGroups.Group(due:today:)`, `TaskItem.isOverdue(today:)`,
`Store.complete(_ item:)`), `Store+Journal` (journal days plus a pure `JournalStream` that turns days into day/gap items with the shown
rule, skipped days, menu limit and placeholder), `Store+Properties` (registry, order, aliases), `Store+Mentions`; the calendar grid next
to `CollectionQuery`.
- `Store+M5` grab-bag; done rules split in three; "log never overdue" twice.
- Overdue predicate five times (`"9999"` sentinels); Mac Tasks' copy of `TaskGroups.add`; "complete this item" four times.
- Journal shown rule, skipped-days walk, 31-day limit, rule above gaps, placeholder on both platforms.

**F6. One date vocabulary in BitKit** (`DailyNotes`: ISO with one Gregorian calendar, `title`, `shortLabel`, `dueWords`, gap label).
- Due words twice with two engines; gap and day labels re-implemented; three ISO converters; `String(format: "%04d-…")` copies.

**F7. Sync: wire types, transport and socket in their own files; `features()` failure is an error, not "an M2 server".**
- Gated fields permanently stripped after a transient `/api/health` failure (bug).
- `applyRemote([], …)` as "persist lastSeq"/"reset"; the transport file holding everything; six copies of the status check.

**F8. Renderers share one dialect layer.** One place for callouts (regex and labels), footnotes, dividers, list depth, the `bit-view`
info codec (`CollectionEmbed.parse`, also used by EditorEngine) and display-math/image detection by the parser's block kinds; HTML no
longer calls into the Typst renderer. Golden tests pin the Typst and HTML output of the sample documents first; output stays identical
except the listed bugs.
- Copied block/inline walks and regexes; HTML calling `TypstRenderer.footnotes`; `bit-view` parsed three times.
- `plain()` turning "$5 and $10" into math in print and on share pages (bug); `$$`/image detection by string.

**F9. Text helpers once:** a `Hangul` table (syllables, 초성) for PageText, FuzzyMatch and KoreanCheck; one attachment-kind rule for
cards and share pages; `PageLink.markdown(id:title:)` for completion, mentions, Seed and Demo; `repeatingDate` returns the rule length;
dead code removed.

**F10. Collection rules in BitKit and one property-editing layer in `CollectionSupport`.** `CollectionQuery.newRowProps`,
`CollectionView.resolve(_:in:)`, `CollectionQuery.datedList`, stable default view ids; `MonthGrid` owns the six weeks, its week start,
`defaultDay(today:)`, the column edges and the month title; `PropValue.parse(_:as:)`, one clear rule (typed empty on a loose page),
one options list and toggle, one meta line, one loose-property menu and registry/Add Property logic used by both grids; menu builders take
a `CollectionContext` instead of a fake snapshot; typed prompt kinds; `PipeTable` editing operations (insert/remove column keep
widths, types and sort in step) used by the Mac table, iPhone grid and table editor; one `TableLook`; one `IconColor` color table, one
`MenuClosure`, one `EdgeFade`.
- All collection/property/table problems listed in §1, including the three bugs (loose-page clear on the Mac, iPhone column types,
  iPhone tapped column).

**F11. Shared journal, tasks and footer models in Apps/Shared** (`PageFooterModel`, `TaskLinger`), with both platforms rendering only.
- Footer assembled twice with different rescan policies; `isDaily` unused; subpages riding the mentions observation.
- Two linger models; the iPhone repeating-task double row (bug).
- Mac footer's raw ISO date vs iPhone's words.

**F12. Editor: shared `BitTextView` logic in one cross-platform file**, per-view metrics on the layout delegate instead of statics, one
`BlockIndex` in the engine, one geometry table (`EditorMetrics`) used by the styler, fragment, hit tests and `BitLook`, one prose filter
and one link-target resolver, and a narrow app API (`markdown`, `isComposing`, `setPage(font:width:)`).
- All editor problems in §1, including the narrow-window attachment mismatch and the missing iPhone forward-delete table guard.

**F13. One completion accept and one iPhone page host.** `Completion.accept` (Apps/Shared) returns a follow-up (`pickImage`,
`pickCollection`); the Mac `CompletionController` and the iPhone editor, journal and collection screen all call it with their own page id
and parent. One iPhone wiring helper (embeds, Quick Look, table editor, attachments) and formatting-bar host.
- Four accept copies; iPhone journal/collection skipping pickers; Mac journal completion offering the day itself (bug).
- Wiring copied three times; collection screen without `openAttachment` (bug).

**F14. Shared presentation vocabulary** (`PageTree.locationLabel`, `PageWidth.title`, share-mode titles, trash retention days, revert
limit per platform as a named constant, `PrintChoice` remembering, `PageSearch.results`), and saving every open editor (journal included)
on quit/resign.
- Copies listed in §1 under app shells; journal edits possibly lost on ⌘Q (bug).

**F15. Comments and tests last.** Remove comments that restate code; fix stale ones. Tests: rewrite the ones tied to internals
(`outboxIsWrittenInTheSameTransaction`, the raw-SQL agenda step, the static `agenda` call), drop the duplicate `SeededRandom`, add the
few tests the moved pure rules need (each must fail without its fix).

## 3. Special cases the system still needs (kept)
Title line always H1 (Q14); inline-math heuristics (M3-15); hidden markers at 0.01 pt (M0-2); 0.8 s send debounce, 1–60 s jittered
backoff, 25 s ping (§17); 30-min revisions (M1-9); log rows never overdue (M5-2); 31-day gap menu (M5-8); `refusesFocus` (M4-1);
`replaceTextDirectly` (M3-10); empty-line caret on iPhone (M2-30); the main-queue hops around TextKit viewport layout (M1-13);
Writing Tools stripping (M0-8); Korean exception tables (M3-1); 50 ms first-frame wait and 6 ms layout slices (M1-18);
IME 0.25 s save retry; skeleton fade (M5-15); the share/blob grace periods on the server.

## 4. Outcome

Six rounds, 85 commits from be67f54, merged into `m5`. Round 6 per-item notes: [round6-packages.md](round6-packages.md),
[round6-apps.md](round6-apps.md); the two check reports it worked from: [checks/](../../untangle/checks/).

**What landed.** F1 to F15 as planned, then the check reports' leftovers: one `BlobRef`, one prose rule (`BlockKind.isProse`),
one ISO date check, `Revision.Reason` with one revision op codec, the Mac probe API in `Checks+Mac.swift` behind `@_spi(Checks)`,
`EditorMetrics.textMargin`, shared place titles and symbols, one attachment-lines helper, `PageSession` and the old AppServices
grab-bag split into their own files, and per-field `Store.setFont` / `setWidth`.

**Bugs fixed along the way** (the only intended behavior changes):
- Sync: a transient `/api/health` failure no longer strips gated fields from pushed ops for good.
- Print and share pages: "$5 and $10" stays text, as in the editor.
- Mac: clearing a checkbox, select or date keeps a loose page's property (typed, empty), as on iPhone.
- iPhone tables: deleting a column keeps the other columns' types; a tap edits the tapped checkbox or date column, not the first.
- Journal, Tasks and both Due today footers roll over at midnight.
- iPhone: a repeating task no longer shows twice for a second after it's checked.
- Mac journal: `[[` completion no longer offers the day itself, and Create gets the right parent.
- iPhone collection screen opens attachments; a journal day's pending edit is saved on ⌘Q and on resign.
- Word count, stats and search skip the lines inside code fences; only real ISO dates reach the agenda and calendar.
- Changing the font no longer rewrites a width synced in between (and the reverse).
- iPhone date pickers follow the week start; the iPhone reports the real version (0.0.1, from `MARKETING_VERSION`).
- PDF export file names follow the Markdown/CSV rule on both apps; Mac back/forward to a deleted page stays put;
  Settings › Edit Daily Template works right after launch.
- Middle dots out of UI text (Trash subtitle, print caption, Aa stats, Revert To detail).
- Found while checking the result: the new quit handler hung any quit made from inside a main-actor task (bench, export,
  snapshot). It now waits only while a save is in flight.

**Not changed, on purpose.** Mac journal days ignore each day's Aa font while iPhone days follow it (an open product question).
Previews still show the LaTeX of display-math lines (changing it would change Recent cards and share `og:description`).
The background-refresh task id stays written in both `project.yml` and AppDelegate.

**Numbers** (Mac, Release, same machine, before at be67f54 / after at the merge):

| | Before | After |
|---|---|---|
| Typing p50, Latin / Korean / structural (3 runs) | 2.8–3.1 / 2.4–2.5 / 3.1–3.4 | 2.8–2.9 / 2.3 / 3.1–3.3 |
| Long note scroll: p99, dropped, height changes | 1.02 ms, 0 of 1,032, 0 | 1.06 ms, 0 of 1,032, 0 |
| 500-row table: open, p50 / p99, dropped, fetch | 279 ms, 2.8 / 8.0, 4, 22 ms | 271 ms, 2.7 / 8.6, 4, 21 ms |
| Journal, 366 days: open, scroll p50 / p99, dropped | 41 ms, 1.42 / 4.09, 0 | 46 ms, 1.42 / 4.17, 0 |

| Code (Swift, apps and packages, tests apart) | Before | After |
|---|---|---|
| Files | 96 | 146 |
| Code lines (non-blank, non-comment) | 25,767 | 25,584 |
| Comment lines | 2,750 | 3,249 (doc comments on the 50 new shared types; restating ones removed) |
| Launch-flag reads outside `LaunchOptions` | 46 | 0 (6 reads left are real preferences) |
| Timed waits / `try?` | 38 / 207 | 35 / 178 |
| Tests | 38 | 52 |
