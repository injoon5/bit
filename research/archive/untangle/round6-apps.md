# Round 6, app shells: check-apps items 3 and 5–33

The items are from [checks/check-apps.md](checks/check-apps.md). Each one was checked against the code at `ad8eca7` before any change.
Items #1, #2, #4 and #26 belong to the parallel package branch. #34 is an open product question.
`Apps/Shared/AttachmentServices.swift` and `RevisionLabels` were not touched.

**Tally: 24 fixed, 4 already fixed, 1 not fixed.**

## Per item

| # | Status | What changed |
|---|---|---|
| 3 | fixed | `CollectionSupport.commit(_:def:old:onLoosePage:row:)` holds the typed-value rule (parse, invalid, clear, compare, write). The Mac `ValueCell`, the iPhone properties grid and the iPhone table cell call it. |
| 5 | already fixed | Round 5 moved the collection timing into `CollectionBench` (IOSBench.swift). The screen no longer reads a launch flag. |
| 6 | already fixed | `-BitSharePage` runs in `LaunchShare` (Bench.swift), called from both apps' LaunchHooks. The iPhone has `LaunchHooks.configure(editor)`. The Mac editor's `defaultTheme`/`setFont` are what that hook calls, the same as on the iPhone, so they stay. |
| 7 | already fixed | `pageId` is non-optional. The bench uses `loadDetached`. |
| 8 | fixed | `MathTypst.source(_:display:size:for: .mask/.svg)` and `MathTypst.fonts`. The editor's formula images and the share SVG produce the same Typst source as before. |
| 9 | fixed | Static `ShareService.url(_:)` and `displayLink(_:)`, built on two private route builders (`s/<slug>` and `s/<slug>/b/<sha>`). `SyncController.server` (the instance property) is gone. |
| 10 | fixed | `PageSession.saveAll()` uses a weak registry of open sessions; `close()` removes a session. The iPhone's `.bitSaveNow` notification and its three observers are gone. `sceneDidEnterBackground` calls `didEnterBackground` directly, with no `main.async` hop. Mac quit and resign use the same call. |
| 11 | fixed | `Export.zip(rootId:name:)` reads the pages and runs `MarkdownExporter.fileName` itself. |
| 12 | fixed | `PDFRendering.fileName(pageId:)` = `MarkdownExporter.fileName(title) + ".pdf"`, used by both apps (behavior change, see below). |
| 13 | fixed | `ContentController.show(_ place: Place)` replaces its `Mode`. The window's `location` and `pageId` are read from it. The sidebar has one `onOpen: (Place) -> Void`. Back, forward and trash no longer set `pageId = nil` to get past the "already there" guard. |
| 14 | fixed | `Place.title`/`Place.symbol` (Journal, Tasks) and `Place.todayTitle`/`todaySymbol` cover the sidebar, the Library rows, the screen and window titles, the Go menu and the quick action. The "Today" button inside the date sheet and the "Open to: Today" setting were left alone: they mean something else. |
| 15 | fixed | The Mac journal's rows are `JournalStream.Item`, with a `byIso` lookup, as on the iPhone. A reload still happens when a shown day's note changes. |
| 16 | fixed | `TodayNote` (Apps/Shared) handles "make today's note on start and on day change" for both journals. It lives in the apps rather than in the store observation, to stay out of BitKit this round. |
| 17 | fixed | `JournalSettings.calendar` is used by all three pickers. One iPhone `DateSheet` has two inits: a value with Clear/Done, or Go to Date with Today, Close and bounds. It replaces `DayPickerSheet` and keeps both layouts as they were. Moved to `Apps/iOS/DateSheet.swift`. |
| 18 | fixed | `PageFooterModel.Content.mentionRows` (20 on the Mac, 30 on the iPhone, as before). |
| 19 | fixed | `PageIcon.defaultSymbol(_:)` and `PageIcon.save(pageId:symbol:color:)` serve both pickers. `.tint` and both pickers go through `IconColor.platformColor(_:)`. |
| 20 | fixed | `SettingsView(onEditTemplate:)` takes a closure. `JournalSettings.openTemplate` and both observers are gone. |
| 21 | fixed | Tasks on both apps use `PageText.untitled`. The Mac PDF fallback now goes through #12. |
| 22 | **not fixed** | The fix (`AttachmentServices.lines(forFiles:)`, dropping the `store` pass-through) lives in AttachmentServices.swift, which the package branch is editing for BlobRef. It is a ten-line follow-up once both branches are merged. |
| 23 | already fixed | `App.page(matching:)` serves `-BitPage` and `-BitSharePage`. |
| 24 | fixed | `SamplePDFs` asks `PDFRendering.font(PrintChoice(template:), pageFont:)`. |
| 25 | fixed | `PDFRendering.choice(_:font:)` builds the print choice. `PrintChoice.stored` is the preview cache key on both apps. The Mac no longer keys templates that have no font choice by font. |
| 27 | fixed | The generated iPhone Info.plist reads `$(MARKETING_VERSION)` and `$(CURRENT_PROJECT_VERSION)` (set through `info.properties`). Both targets share an `app` settingGroup (name, bundle id, version, icon, isolation). The BG task id is still written twice (plist and `AppDelegate.refreshTask`). |
| 28 | fixed | The Mac scroll sweep runs on `sweepSteps`. `SweepTrack` (heights, knob going backward, summary), `onlyHiddenMarkers(between:_:in:)` and `imeSpots(in:)` are in Bench.swift. The three iPhone benchmarks share one `frames(_:)`. Report keys are unchanged. |
| 29 | fixed (last, pure move) | AppServices.swift keeps `App`, `PageSession` and `RevisionLabels`, the parts the other branch edits. New files: Trash, RecentPages, PageTree (with PageSearch), PageIcon (with the tints), Export. Out of Sheets.swift: SearchResultsViewController, MovePageSheet, TrashViewController, PageSettingsSheet, IconPickerSheet, ShareExport. Sheets.swift keeps PageActions, the preview and the fitting-sheet plumbing, so the other branch's possible edits there still land. Also moved: PageRouter, `UIImageView+Repeat`, and the Mac CompletionCell/HighlightRowView. A line-multiset check confirmed that only imports and section marks differ. |
| 30 | fixed | `SettingsView`/`SettingsModel` (file `SettingsView.swift`). The week-start values are `JournalSettings.monday`/`.sunday`. |
| 31 | fixed | `Store.setFont`/`setWidth` set one field inside the write. `setSettings` is gone. The op's field names are unchanged, and it still carries only the changed field, since `commit` already diffs fields. |
| 32 | fixed | Inlined `signedOutElsewhere`, `PDFRendering.choice(for:)` and `PropertiesGridView.set`. `PageTree.rowCounts` is private. |
| 33 | fixed | The "new page" row is built in one place (`createItem(_:pinned:)`). The iPhone strip asks `items(…, listsCreate: false)` instead of filtering the row back out. Both titles stay as they were. |

## Bugs found and fixed

- **Aa settings could undo a synced change** (#31). Changing the font read the page's width on the main actor, then wrote both fields. If a width arrived from another device in between, the old width was written back with a newer clock, so it won.
- **The iPhone date sheet ignored the week start** (#17). Date properties and calendar cells used the system's first weekday. Go to Date and the Mac followed Settings.
- **The iPhone reported version 1.0** (#27), while `MARKETING_VERSION` (and the Mac) say 0.0.1.
- **PDF file names** (#12). The Mac used the window title unsanitized (for example, "Daily Template" for the template). The iPhone replaced only "/" and fell back to "Page". Both now follow the Markdown and CSV rule, falling back to "Untitled".
- **Mac back/forward to a page that no longer exists** (#13). The window set `pageId = nil` first, so a failed open left it believing no page was open while the editor still showed one. It now stays where it was.
- **Mac "Edit Daily Template…" in Settings did nothing before launch finished** (#20): its observer was registered after `App.prepare`.
- **Middle dots in UI text:** the Mac Trash subtitle now reads "path, trashed …" and the iPhone print caption "Title — summary".

## Visible changes

Only the bug fixes above: PDF file names, the iPhone version string, the week start in the date sheet, and the two punctuation changes. Storage, the sync payloads, the share HTML and every launch flag are unchanged. tools/README.md still matches the flags.

## Better left alone, or for later

- **PageSession:** it belongs in its own file, but the package branch edits its `"conflict"` reason (#4). Move it after the merge, and rename Sheets.swift (now page actions and the fitting-sheet helper) at the same time.
- **Middle dots outside this scope:** `RevisionLabels.detail` (other branch) and `PageText.Stats.detail` in BitKit (the Aa sheet's counts line) still use "·".
- **The BG refresh id** is in both project.yml and `AppDelegate.refreshTask`. Deriving it from the bundle id would save one literal and add indirection.
- **The 22 special cases** in check-apps.md are unchanged. The `TodayNote` and `saveAll` rewrites keep the IME retry, `lastWrite` chaining, the 0.5 s debounce and the inactive-app immediate save.

## Verification

- `swift test` (BitKit): 51 tests pass.
- `xcodegen`, then Mac and iPhone (iPhone 17 Simulator destination) Debug builds succeed with no warnings in Apps/.
- Smoke runs, each on a scratch store with `-BitBackground YES`, each quitting by itself:
  - journal bench (`-BitSeedJournal 60`): 61 days, open to drawn 48 ms, 0 dropped frames;
  - collection bench (`-BitSeedCollection 500`): opened in 283 ms;
  - scroll and IME benches: same report keys;
  - `-BitExportMarkdown`: 23 files;
  - `-BitExportPDF` with `-BitFont sf`.
