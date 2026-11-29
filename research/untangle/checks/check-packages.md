# Check pass: Packages/BitKit (Sources, Tests) and Packages/BitTextKit/Sources

Read every Swift file in the three trees (plus the Apps call sites each finding names). Ranked, most worth fixing first.

## Ranked findings

1. **Packages/BitKit/Sources/BitKit/Render/HTMLRenderer.swift:327** vs **Packages/BitTextKit/Sources/BitTextKit/CollectionSupport.swift:319**: "which columns a view shows" is written twice and the two copies give different results. Share pages list them in `visible` order. The Mac and iPhone panes list them in schema order. `hiddenMenu` (CollectionSupport.swift:312) adds a re-shown column to the end of `visible`, so after Hide then Show the share page orders columns differently from the app.
   Fix: add one `CollectionView.columns(_ schema:)` in BitKit/Store/Properties.swift and call it from HTMLRenderer, CollectionPane+Mac.swift:298 and the two iPhone call sites. Pick schema order, which is what the apps show. [hidden][behavior?]

2. **Packages/BitTextKit/Sources/BitTextKit/BitTextView+Mac.swift:15 / BitTextView+iOS.swift:25** (`public let engine`): the apps still reach into the engine, which F12's narrow app API was meant to stop.
   - They set `engine.theme` directly in Apps/iOS/JournalViewController.swift:339-341 and :402-404, CollectionViewController.swift:171-173 and Sheets.swift:157-159. Setting it this way skips what `setPage` also does: the Mac column insets and the typing attributes.
   - They set `engine.titleAccessoryHeight` in Apps/Mac/EditorViewController.swift:153 and :172, and Apps/iOS/EditorViewController.swift:163.
   - The doc comments tell callers to do this: BitTextView+Mac.swift:207 and BitTextView+iOS.swift:225.
   Fix: add `BitTextView.theme` (setting it goes through `setPage`'s follow-ups) and `titleAccessoryHeight`. Make `engine` internal, and expose only `document` and `stats` under `@_spi(Checks)` for the benches and SelfChecks. [needless]

3. **Packages/BitKit/Sources/BitKit/Render/HTMLRenderer.swift:208, :247; Store/Store+Collections.swift:103; Store/Blobs.swift:58; Store/PageText.swift:187**: the `blob:<sha>` reference format is written or parsed with `dropFirst(5)` or a regex in five BitKit places. The app has its own copies at Apps/Shared/AttachmentServices.swift:20-24, :57, :97 and :108, and the 64-character check exists only in the app's copy.
   Fix: add one `BlobRef` in Blobs.swift (`sha(of:)` and `source(_ sha:)`) and use it in all of these places. Use it also for the image/mime rule: `BlobInfo.isImage` at Blobs.swift:18 vs `mime.hasPrefix("image/")` at AttachmentServices.swift:39. [hidden]

4. **Packages/BitTextKit/Sources/BitTextKit/EditorEngine.swift:243-246** vs **Packages/BitKit/Sources/BitKit/Render/RenderPage.swift:67 and HTMLRenderer.swift:173**: the editor and share pages read a `bit-view` fence line in two different ways.
   - The editor needs an opening fence of exactly "```" and a closing fence within 3 lines.
   - Share pages trim any run of `` ` `` or `~`, so `~~~bit-view` and four-backtick fences, which the editor shows as plain code, become a collection on the share page.
   Fix: add `CollectionEmbed.parse(fenceLine:)` in BitKit/Markdown/SlashCommands.swift with one trim rule, used by both. [hidden][behavior?]

5. **Packages/BitTextKit/Sources/BitTextKit/CollectionPane+Mac.swift:694-768, PropertiesView+Mac.swift:302-345, TableView+Mac.swift:536-549**: F1 moved the self-tests and screenshot hooks to the app, but the probe API they need is still on production views:
   - `probeCursors`, `hitProbes`, `HitProbe` and `recording` on MacCollectionPane
   - `showForScreenshot` (which re-implements the drag ghost's placement) and `probeCursors` on MacPropertiesView
   - the `CheckableTable` protocol

   Fix: move them into one `@_spi(Checks)` file (`Checks+Mac.swift`) and make the few private members they read internal. Drop `showForScreenshot`'s copy of the reorder ghost: have it call a shared `placeGhost(at:)`. [refactor-leftover]

6. **Packages/BitKit/Sources/BitKit/Store/PageText.swift:75, :132, :239**: `wordCount`, `stats` and `searchForms` skip only `.codeFence` lines, so the code lines inside a fence count as words and characters and go into the search index. The doc at :92 says "code blocks don't count". This was already true before the refactor.
   The "which blocks are prose" rule is also written four times with four different lists:
   - PageText.swift:173 (`preview`)
   - Store+Mentions.swift:55 and :60
   - EditorEngine.swift:502-517 (`isProseLine` and `isProse`)
   Fix: add `BlockKind.isProse` and `InlineStyle.isProseRun` in BitKit/Markdown/MarkdownTypes.swift and use them in all four places. That also fixes the counts. [hidden][behavior?]

7. **Packages/BitTextKit/Sources/BitTextKit/MarkdownStyler.swift:238**: the editor keeps its own footnote regex, `\[\^([^\]\s]+)\](:?)`, next to Dialect's two (Dialect.swift:12 and :61), although F8 says footnotes live in one place.
   Fix: give `Dialect` a public `footnoteRanges(in:)` that returns the ref, id and definition ranges, and have the styler use it. [refactor-leftover]

8. **Packages/BitKit/Sources/BitKit/Store/Store+Tasks.swift:163, Store/CollectionCalendar.swift:91, Store/DateQuery.swift:68**: date property values pass as ISO dates on `count == 10` alone, so any 10-character text is placed on the agenda or calendar. DateQuery adds its own split check. F9's one shape check is `LineParser.isISODate` (LineParser.swift:491).
   Fix: call `LineParser.isISODate` in all three. [hidden]

9. **Packages/BitKit/Package.swift:19-20**: the test target still depends on GRDB "because KoreanTests reads the page_search index directly". No test imports GRDB since 8797b7d and 6f4170c rewrote them.
   Fix: drop the GRDB product from `BitKitTests` and the comment. [refactor-leftover][surplus]

10. **Packages/BitTextKit/Sources/BitTextKit/BitLayoutFragment.swift:17-18, BitTextView+Shared.swift:36-37 and :122-124, EditorEngine.swift:407 and :413**: the layout delegate keeps copies of the engine's `containerWidth` and `attachmentMaxHeight`.
    - The view writes them in two places.
    - Their defaults are a third copy of 680 (`PageWidth.standard`) and 416 (16 × 26).
    - Nothing updates them on a theme change.
    Fix: have the delegate hold a weak engine and read both values from it, or have the engine set them in its `containerWidth` `didSet`, and drop the default literals. [hidden]

11. **Packages/BitTextKit/Sources/BitTextKit/TableCells.swift:50-75**: `TableCellText.attributed` repeats `RenderPage.pieces` (RenderPage.swift:131): mark hidden markers, then split the line into runs and plain text.
    Fix: make the pieces walk public on `LineStyle` in BitKit, e.g. `visiblePieces(_ line:)`, and use it in both. [hidden]

12. **Packages/BitKit/Sources/BitKit/Store/Store.swift:215-226** vs **Store/Store+Sync.swift:284-295**: the `revision` op's fields are encoded by hand in one file and decoded by hand in the other. The milliseconds date code copies `JSONValue.time` and `dateValue` (PageFields.swift:72 and :77), and the field names sit apart from the page-field table.
    Fix: add a small `RevisionFields` codec next to `PageField`, using the same time helpers. [hidden]

13. **Packages/BitTextKit/Sources/BitTextKit/AttachmentInsert.swift:14**: a regex re-reads the list, task and quote markers that the parser already put on `line.style`.
    Fix: treat a line as bare when it is `.blank`, or a bullet, task, ordered or quote line with `contentStart` at or past its trimmed end. [hidden]

14. **Packages/BitTextKit/Sources/BitTextKit/CalendarGrid+Mac.swift:237, CollectionPane+Mac.swift:809 and :849**: `r.icon ?? "doc.text"`, and the app has five more copies (e.g. Apps/iOS/CollectionViewController.swift:516). Two more defaults are re-implemented:
    - BitLayoutFragment.swift:237 writes the literal "Untitled" instead of `PageText.untitled`.
    - CollectionPane+Mac.swift:306 re-implements `displayTitle`.
    Fix: add `CollectionRow.symbol`, the way `Page` and `PageSummary` have it, and use `PageText.untitled` and `page.displayTitle`. [hidden]

15. **Packages/BitKit/Sources/BitKit/Samples/Seed.swift:81 and :89, DemoContent.swift:39, :42, :131 and :134**: several sample formats are written by hand.
    - The `bit-view` fences repeat `CollectionEmbed.markdown(collection:view:)`, which gives the same text.
    - Seed.swift:89 has the literal "On writing slowly" instead of `SampleDocuments.Titles.sample`.
    - The print templates are passed as `"speech"` and `"report"` strings instead of `PrintTemplate.….rawValue`.
    Fix: use the named helpers and constants. [refactor-leftover]

16. **Packages/BitTextKit/Sources/BitTextKit/TableChrome+Mac.swift:31-39 and :55-67** vs **TableView+iOS.swift:366-386**: the Mac and iPhone tables each work out the same booktabs rule rects and the sort chevron's place, including the right-aligned swap.
    Fix: add `TableLook.ruleRects(rows:rowHeight:width:hair:)` and `TableLook.chevronLayout(text:chevron:align:)`, and keep only the platform drawing calls in each file. [hidden]

17. **Packages/BitKit/Sources/BitKit/Store/Store+Collections.swift:36 and :47**: the starter "Status" column (Not started / In progress / Done) is written twice.
    Fix: add `static let starterStatus` (a `PropDef` factory) and use it in both. [hidden]

18. **Packages/BitKit/Sources/BitKit/Store/Store.swift:417**: `purgeTrash(olderThan days: Int = 30)` repeats `Trash.retentionDays` (Apps/Shared/AppServices.swift:73), and the only caller passes the value anyway.
    Fix: drop the default. [surplus]

19. **Packages/BitKit/Sources/BitKit/Render/TypstRenderer.swift:322**: `formatDate` parses ISO with its own Gregorian DateFormatter, a leftover of F6's three converters. It should use `DailyNotes.date(fromISO:)`. Separately, `quoted` at :317 is the same escaping as `MarkdownExporter.yamlString` (MarkdownExporter.swift:131).
    Fix: use `DailyNotes.date(fromISO:)` in `formatDate`, and keep one escaper. [refactor-leftover]

20. **Packages/BitKit/Sources/BitKit/Store/Store+Journal.swift:89 and DailyNotes.swift:92**: both split off the title line again, although PageText.swift:44 `splitTitle` is "the one first-line split".
    Fix: use `PageText.splitTitle(_:).rest` in both. [refactor-leftover]

21. **Packages/BitKit/Sources/BitKit/Store/CollectionCalendar.swift:40 and :48-51**: `MonthGrid` keeps its own `String(format: "%04d-…")` and its own ISO split, the copy F6 removed elsewhere. The split also falls back to year 2026.
    Fix: use DailyNotes' ISO helpers. [refactor-leftover]

22. **Packages/BitKit/Sources/BitKit/Store/Store+Tasks.swift:164**: a `PageSummary` is built field by field from a `Page`, so a new summary field has to be added here too.
    Fix: add `PageSummary.init(_ page: Page)` in PageModels.swift. [hidden]

23. **Packages/BitKit/Sources/BitKit/Store/Store+Sync.swift:155-157 and :100-103; Sync/ShareSync.swift:57-58**: three small surplus items.
    - `resetToSnapshot()` only forwards to `setLastSeq(0)`.
    - `lastSeq` repeats the `meta` SQL instead of calling `meta(Self.lastSeqKey)`.
    - ShareSync writes the "share.uploaded." prefix literal again next to `metaKey`.
    Fix: inline `resetToSnapshot` or keep it as the only name, read `lastSeq` through `meta()`, and add a `metaPrefix` constant. [surplus]

24. **Packages/BitKit/Sources/BitKit/Store/Store+Tasks.swift:98**: the test seams and test files need some tidying.
    - `taskGroups(today:)` is public but only tests call it, like `outbox()` at Store.swift:527 and `agenda(_:today:)` at Store+Tasks.swift:118.
    - `koreanNormalizationAndCounts` sits in `MergeTests` (Tests/BitKitTests/StoreTests.swift:213).
    - SyncSocket.swift:7-40 marks members `public` on an internal actor.
    Fix: make `taskGroups` internal, move the Korean test to KoreanTests, and drop the stray `public`s. [needless]

25. **Packages/BitTextKit/Sources/BitTextKit/PropertyGrid.swift:43, :47 and :123; CollectionSupport.swift:263; Store+Properties.swift:46, :54 and :59**: `type == .select || type == .multiSelect` is spelled out 7 times.
    Fix: add `PropType.hasOptions`. A further dead fallback: `CollectionSupport.view(_:in:)` at CollectionSupport.swift:43 can't be reached, because every `CollectionContext` carries complete views. [hidden][surplus]

## Special cases the system still needs (29)

1. Store.swift:199: a revision at most every 30 minutes of editing (M1-9).
2. Store.swift:300: two equal sibling keys from offline creates fall back to appending after the lower one.
3. Store.swift:378: Restore matches a subtree by `trashedAt` within 1 ms.
4. Store.swift:445 and Store+Sync.swift:188: a newer full create brings a tombstoned id back (daily notes).
5. Store.swift:505: the ancestors walk stops after 64 levels (protects against a cycle).
6. Store.swift:555: search terms of 1–2 characters use LIKE, because trigram FTS can't index them; Hangul and 초성 terms use the shadow index.
7. Store+Collections.swift:84-94: a row preview cache keyed by `updatedAt`, cleared at 5000 entries (M4 bench).
8. Store+Tasks.swift:154: a log's rows never go overdue (M5-2).
9. Store+Journal.swift:29 and :56: the 31-day gap menu (M5-8), and a 4000-day cap on the skipped-days walk.
10. Recurrence.swift:123: the next-date loop stops after 10 000 steps.
11. Store+Mentions.swift:29 and :93-97: names of at least 2 characters; a Hangul particle may follow a name; 200 candidates, at most 50 results.
12. LineParser.swift:287-313: inline-math heuristics, so "$5 and $10" stays text (M3-15).
13. LineParser.swift:21: the title line is always H1 (Q14).
14. KoreanCheck.swift:78-171: the Korean exception tables (M3-1).
15. HTMLRenderer.swift:206: share pages keep showing `.md` and `.json` attachments as images, so the output stays identical.
16. TypstRenderer.swift:144, :190 and :207: speech notecard section names, the letter's signature dash, the report's abstract moved under the title.
17. SyncEngine.swift:44 and :173: a 0.8 s send debounce and a 1–60 s jittered backoff (§17).
18. SyncEngine.swift:282: push chunks of at most 700 000 bytes (Cloudflare's 1 MiB WebSocket limit).
19. SyncEngine.swift:103-106: `waitUntilIdle` polls every 50 ms (launch catch-up and background refresh).
20. SyncSocket.swift:14, :24, :66 and :71: a 25 s ping, an 8 MiB message cap, "pong" filtered out, close code 4001 means unauthorized.
21. FullLayout.swift:34 and :54: a 50 ms first-frame wait and 6 ms layout slices (M1-18).
22. EditorEngine.swift:245: a `bit-view` fence must close within 3 lines.
23. EditorEngine.swift:639 and :714: a 120 ms marker fade, none with Reduce Motion.
24. BitFonts.swift:29 and :120: the Nanum Hangul scale of 0.93 and a synthetic italic slant of 0.2 for Hangul.
25. BitTextView+Shared.swift:131-138 and TableView+Mac.swift:281-288 and :418: main-queue hops around TextKit viewport layout and table reloads (M1-13).
26. BitTextView+Mac.swift:360 and BitTextView+iOS.swift:683: "was this a click or tap" windows of 0.5 s and 0.6 s.
27. BitTextView+iOS.swift:127 and :376-390: Korean spelling passes 1.0 s after typing pauses (0.6 s after load), 150 lines a pass, 0.05 s between passes. Also kept from the earlier list: `refusesFocus` (M4-1), `replaceTextDirectly` (M3-10), the empty-line caret (M2-30), and scrolling to the top at location 0 (M0-14).
28. TableView+Mac.swift:228: a 0.4 s debounce before resized column widths are written.
29. Attachments.swift:51, :74 and :110, MathImages.swift:49, Attachments.swift:127 and CollectionPane+Mac.swift:917:
    - cache caps: 300 images, 120 prepared images, 600 formulas
    - a missing blob's info isn't cached
    - the 0.2 s skeleton fade (M5-15)

Not in the kept list but still in general code, and still needed by the launch hooks:
- CollectionSupport.swift:33 `forcedKind`, for `-BitCollectionKind`.
- Errors that are only printed: Store.swift:669 and CollectionSupport.swift:61.
