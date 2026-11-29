# 6 — Mac app shell (Apps/Mac minus Journal/Tasks and the editor footer)

Files read in full: AppDelegate, MainWindowController, SidebarViewController, EditorViewController (non-footer),
ContentController, QuickOpenController, CompletionController, PagePopovers, PDFExport, MacBench, Snapshot,
EditMenuCleaner; counterparts read: iOS AppDelegate, PDFExport, IOSBench, Sheets (search/trash/Aa/share parts),
EditorViewController (completion/pickers), JournalViewController (completion); Shared LaunchOptions, AppServices,
PDFRendering, AttachmentServices (install), ShareService/SyncController (flag lines).

## 1. Map

**AppDelegate.swift** (432) — `@main enum Main`, `AppDelegate` (launch, windows, Settings window, Trash, template
observer, save on terminate/resign), `WindowRestorer: NSWindowRestoration`, `enum MainMenu { static func build() -> NSMenu }`,
`RevertMenuDelegate` (File ▸ Revert To).
- API used elsewhere: `AppDelegate.shared`, `newWindow(pageId:show:) -> MainWindowController` (MainWindowController,
  QuickOpen, Sidebar via MWC), `windowClosed(_:)`, `windows` (MWC init for frame autosave), `current`,
  `showTrash(_:)`/`openQuickly(_:)` (MWC toolbar/screenshot). `WindowRestorer` set in MWC init.
- Launch: `applicationWillFinishLaunching` (appearance, menu, `App.store`), `applicationDidFinishLaunching`
  (math renderer, TextKit1 trip test, prepare, sync/share start, launch page, activation, debug layout, `runLaunchTasks`).
  `runLaunchTasks(_:options:)` is the whole screenshot/snapshot/export/bench dispatcher (lines 75–166).

**MainWindowController.swift** (701) — `MainWindowController: NSWindowController` (split view, toolbar, history,
places, page actions, focus mode, restoration, `showForScreenshot`), plus `SidebarFooterController`
(New Page bar, aligned from sidebar geometry), `SidebarActionRow: NSControl`, `SoftEdgeAccessory`,
`SidebarSearchController` + `LauncherSearchField` (sidebar search that opens Open Quickly).
- API: `static pageKey`, `editor`, `content`, `pageId`, `location`, `open(_ id:, recordHistory:)`, `openDay(_:)`,
  `isFocusMode`, `toggleFocusMode(_:)`, `showForScreenshot(_:)`, `runBenchmarks(_:)`, ~20 `@objc` menu actions.
- Users: AppDelegate, MainMenu selectors, WindowRestorer, QuickOpenController (`open`, `window`), CompletionController
  (`pageId` via `window.windowController`), PageSettingsViewController (`isFocusMode`, `toggleFocusMode`), MacBench
  (`editor`, `content.journal`, `open`), Sidebar context menu (selectors `newSubpage`, `exportMarkdown`, `trashPage`).
- Flags: `LaunchOptions.current.font` (84), `BitQuery` (350, 443), `BitCaretAfter` (371), `BitImages` (420).

**ContentController.swift** (65) — `ContentController: NSViewController`, `enum Mode { page, journal, tasks }`,
`static journalId = ":journal"`, `tasksId = ":tasks"`, `show(_ mode:)` (saves/stops the old child, starts the new).
- Users: MainWindowController, SidebarViewController (ids), MacBench (`journalId`).

**EditorViewController.swift** (non-footer part, ~1–476) — `EditorViewController` (text view in `EditorDocumentView`,
properties grid, collection pane, word count, Aa popover, font/width menu actions, CSV export, Quick Look, PDF/print
entry, `placeCaret` screenshot hook), `EditorDocumentView` (lays out text, collection pane, footer).
- API: `textView`, `scrollView`, `session`, `onOpenPage/onOpenDate/onPageChanged`, `show(pageId:)`,
  `loadDetached(_:)` (bench only), `saveNow()`, `revert(to:)`, `close()`, `focusTitle()`, `focusEnd()`,
  `showSettings(pageId:from:window:)`, `setFocusMode(_:)`, `setFont(_:)` (only for `-BitFont`), `placeCaret(after:selectingThrough:)`
  (screenshots), `exportPDF/printPage/exportCSV/addProperty/toggleCollection/useSFPro/useNewYork/setPageWidth` (menus).
- Users: MainWindowController, AppDelegate (`saveNow`, `placeCaret`, `textView`, `scrollView`), MacBench.

**SidebarViewController.swift** (534) — source-list outline (Today, Tasks, Journal, Pinned, Pages tree), counts,
drag to move, context menu, inline rename, icon picker popover; `SidebarCell`.
- API: `onOpen`, `onOpenPlace`, `onOpenInNewWindow`, `onCellGeometry`, `reveal(_:)`, `clickedPageId`,
  `showIconPicker(for:)`. Users: MainWindowController only. Persists `BitSidebarExpanded` (UI state, not a flag).

**QuickOpenController.swift** (434) — `QuickOpenController.shared` (⌘O glass panel: `show(for:query:)`, `close()`),
`KeyPanel`, **and** unrelated `TrashWindowController` (View ▸ Trash) and `enum MarkdownExportFlow { static func run(rootId:name:window:) }`.
- Users: AppDelegate (`openQuickly`, `exportAllMarkdown`, `showTrash`), SidebarSearchController, MWC (`exportMarkdown`, screenshot).

**CompletionController.swift** (444) — `CompletionController: BitTextViewCompletionDelegate` (`init(textView:)`, `close()`;
`[[`/`@`/`/` panel placement, slash pickers for /image and /collection), `HighlightRowView(radius:)`,
`CompletionCell(style: .menu|.spotlight)` (+ `menuRowHeight`, `spotlightRowHeight`, `menuTextOffset`, `menuWidth(for:)`),
`MenuAction.item(_:_:)`.
- Users: EditorViewController, JournalDayCell (JournalViewController.swift:331); `CompletionCell`/`HighlightRowView`
  also used by QuickOpen and Trash.

**PagePopovers.swift** (480) — `FittingPopoverViewController` (base: `install(_:insets:)`, `formLabel`),
`PageSettingsViewController(pageId:text:window:)` (Aa: font, width, share mode/link/copy/edit/update, focus, counts),
`IconPickerViewController(pageId:)`, `SymbolItem`.
- Users: EditorViewController.showSettings, SidebarViewController.showIconPicker.

**PDFExport.swift** (274) — `enum PDFExport { run(_ action:pageId:markdown:font:from:) }`, `PrintSheetController`
(template list, live preview, font control, remembers choice, save panel / print operation).
- Users: EditorViewController.exportPDF/printPage, MWC screenshot (`print`, `export`). iPhone twin: Apps/iOS/PDFExport.swift.

**MacBench.swift** (715) — `MacBench(window:)`, `run(_ which: Set<String>) async` (open, scroll, vsync, caret, typing,
menus, collection, journal, ime), `FrameDriver` (NSView display link), `enum LongText`.
- Users: AppDelegate (`-BitBench`), MWC.runBenchmarks (Debug menu). Flags: `BitCollectionKind` (83, 116).
  Twin: Apps/iOS/IOSBench.swift (own `FrameDriver`, own `LongText`, `JournalBench`).

**Snapshot.swift** (30) — `enum Snapshot { static func write(window:to:) }` (PDF-path render to PNG). Users: AppDelegate.

**EditMenuCleaner.swift** (29) — `EditMenuCleaner.shared` (NSMenuDelegate stripping Writing Tools, M0-8). Users: MainMenu.

**Shared pieces the Mac uses** — `LaunchOptions` (8 flags; file also holds `benchLog`, `BenchReport`, `FrameStats`),
`App.store/prepare/launchPage`, `PageSession`, `PageTree`, `RecentPages`, `Completion.items/slashEdit/insertion`,
`Export.zip`, `RevisionLabels`, `PDFRendering` (options/render/thumbnail/`runFromLaunchArgument`/`installMathRenderer`),
`AttachmentServices`, `ShareService`, `SyncController`, `JournalSettings`, `SyncSettingsView` (SwiftUI Settings).
Copied instead of shared: search ranking, path label, share-mode mapping, print "remember" logic, completion accept,
pickers, Trash UI copy, markdown export flow, bench scaffolding (see §2).

### Launch flags read in Apps/Mac (and in Shared/BitTextKit code that runs in the Mac app)

| Flag | Where read | How |
|---|---|---|
| `-BitAppearance` | AppDelegate.swift:24-29 | LaunchOptions (`.appearance`) |
| `-BitFont` | MainWindowController.swift:84; AppDelegate.swift:155 (PDF) | LaunchOptions (`.font`) |
| `-BitExportPDF` | AppDelegate.swift:153; again Shared/PDFRendering.swift:112 | LaunchOptions (`.exportPDF`), read twice |
| `-BitBench` | AppDelegate.swift:160-162 | LaunchOptions (`.bench`) |
| `-BitQuitAfterBench` | AppDelegate.swift:163 | LaunchOptions (`.quitAfterBench`) |
| `-BitPage` | via `App.launchPage()` AppServices.swift:63 (called AppDelegate.swift:51) | LaunchOptions (`.page`) |
| `-BitSeed` | AppServices.swift:28 (App.prepare) | LaunchOptions (`.seed`) |
| `-BitDatabase` | AppServices.swift:16 (store); SyncController.swift:86, 269 | UserDefaults directly in AppServices (comment: LaunchOptions is main-actor); LaunchOptions in SyncController |
| `-BitTripTextKit1` | AppDelegate.swift:37 | UserDefaults |
| `-BitBackground` | AppDelegate.swift:63 | UserDefaults |
| `BIT_DEBUG_LAYOUT` (env) | AppDelegate.swift:64 | ProcessInfo environment |
| `-BitInputSource` | AppDelegate.swift:78 | UserDefaults |
| `-BitShow` | AppDelegate.swift:87, 98, 117, 128 (4 reads) → MWC.showForScreenshot:347, MacPropertiesView.showForScreenshot | UserDefaults |
| `-BitSnapshot` | AppDelegate.swift:104, 117, 123 | UserDefaults |
| `-BitQuitAfterSnapshot` | AppDelegate.swift:111, 138 | UserDefaults |
| `-BitCaretAfter` | AppDelegate.swift:124; MainWindowController.swift:371 | UserDefaults |
| `-BitSelectThrough` | AppDelegate.swift:127 | UserDefaults |
| `-BitScrollFraction` | AppDelegate.swift:129 | UserDefaults |
| `-BitExportMarkdown` | AppDelegate.swift:141 | UserDefaults |
| `-BitQuery` | MainWindowController.swift:350, 443 | UserDefaults |
| `-BitImages` | MainWindowController.swift:420 | UserDefaults |
| `-BitCollectionKind` | MacBench.swift:83, 116; also BitTextKit CollectionSupport.swift:33 | UserDefaults (3 reads) |
| `-BitSeedExtra/-BitDemo/-BitDemoPhotos/-BitDemoPDF/-BitSeedCollection/-BitSeedJournal` | AppServices.swift:29-56 | UserDefaults |
| `-BitTemplate` | PDFRendering.swift:113 | UserDefaults |
| `-BitSharePage` | ShareService.swift:39 | UserDefaults |
| `-BitServer/-BitDevSignIn/-BitSyncLog` | SyncController.swift:41, 62, 84 | UserDefaults |
| `-BitDelayImages` | BitTextKit Attachments.swift:106 | UserDefaults (inside the package) |

So 7 of ~30 flags go through `LaunchOptions`; the rest are scattered `UserDefaults.standard` reads. Undocumented in
tools/README.md and PLAN.md: `BitTripTextKit1`, `BIT_DEBUG_LAYOUT`, `BitScrollFraction`, `BitSelectThrough`,
`BitExportMarkdown`, `BitCaretAfter`, `BitQuery`. (Non-flag defaults in the area: `BitSidebarExpanded`, autosave names
`BitSplit`, `BitMainWindow`, `BitTrash2`.)

## 2. Problems

**Launch and app delegate**
- AppDelegate.swift:75-166 — `runLaunchTasks` is an order-dependent chain: `-BitShow` is parsed four times with four
  different meanings/delays (87 cursors|hits → return; 98 propreorder|addproperty → return; 117 any value without a
  snapshot; 128 any value with a snapshot), `BitExportMarkdown` returns before `exportPDF`/bench but after a snapshot task
  is already scheduled; the valid combinations exist only in the code's ordering. [hidden]
- AppDelegate.swift:25-29 — appearance string → appearance mapping copied in Apps/iOS/AppDelegate.swift:49-53
  (`"dark"/"light"`, NSAppearance vs overrideUserInterfaceStyle). [hidden]
- AppDelegate.swift:49 — Mac always starts `SyncController`/`ShareService`, even for `-BitBench`/`-BitExportPDF`/snapshots;
  iOS skips them when benchmarking (iOS AppDelegate.swift:68). Same launch policy, two answers. [hidden]
- AppDelegate.swift:160-165 vs Apps/iOS/EditorViewController.swift:151-158 — the bench/PDF-export entry is in the app
  delegate on Mac but inside the iPhone editor's `viewDidLoad`; iPhone ignores `quitAfterBench`. [hidden]
- AppDelegate.swift:36 + Shared/PDFRendering.swift:63-64 — `installMathRenderer()` also calls `AttachmentServices.install()`,
  which sets `Attachments.info/load`, `CollectionSupport.store` and `firstWeekday`; the name hides it. It runs in
  `applicationDidFinishLaunching`, after AppKit's window restoration (WindowRestorer:262-268 → MWC init → `editor.show`),
  so a restored collection page / attachment can be built before those hooks exist (PLAUSIBLE; `CollectionSupport.store`
  is optional). [hidden]
- AppDelegate.swift:252-258 — `applicationWillTerminate`/`WillResignActive` save only `wc.editor`; a journal day's pending
  0.5 s save timer is not flushed (MainWindowController.swift:460-463 saves both; ContentController.show:48 too). ⌘Q
  right after typing in the journal can drop the last edit (PLAUSIBLE). [hidden]
- AppDelegate.swift:183-187 — `current` getter creates a window as a side effect (used by `openQuickly`, template
  observer, reopen). [needless]
- AppDelegate.swift:141-151 — `-BitExportMarkdown` re-implements the export (Export.zip + copy) next to
  `MarkdownExportFlow` (QuickOpenController.swift:413-433) and iOS `ShareExport.markdown` (Sheets.swift:751-767). [hidden]
- AppDelegate.swift:116 — comment points to `tools/rectshot.sh`, which doesn't exist (tools/ has shot.sh, macshot.sh). [surplus]
- AppDelegate.swift:266 + ContentController.swift:10-11 + AppServices.swift:66 + SidebarViewController.swift:214, 229 —
  the "place id starts with `:`" convention (`:journal`, `:tasks`) is re-parsed by string prefix in four files. [hidden]
- AppDelegate.swift:358 — Format menu labels widths with `rawValue.capitalized`; PagePopovers.swift:71 hardcodes
  `["Narrow","Standard","Wide"]` assuming `PageWidth.allCases` order; iOS Sheets.swift:390-392 has a switch. Three labelings. [hidden]
- AppDelegate.swift:420-425 — Revert To shows 30 versions; iOS EditorViewController.swift:268 shows 20; "No Earlier
  Versions" string copied. [hidden]
- AppDelegate.swift:396-398 — Debug ▸ Run Editor Benchmarks ships unconditionally (no `#if DEBUG`), with a hardcoded
  bench set at MainWindowController.swift:330-332. [surplus]

**MainWindowController**
- MainWindowController.swift:84 — a launch flag read in every window's init; it is the only reason
  EditorViewController has `defaultTheme` + `setFont` (EditorViewController.swift:23, 328-333, 337). [needless]
- MainWindowController.swift:346-446 — 100 lines of screenshot hooks and self-tests (`emptycaret`, `spelling`, `images`,
  `tabletest`) inside the window controller; the doc comment lists 5 of 13 values; values are split with
  AppDelegate (cursors/hits/propreorder/addproperty) and BitTextKit `MacPropertiesView.showForScreenshot`. [needless]
- MainWindowController.swift:352-359 — `-BitShow trash` trashes pages titled "Typography"/"Notes on AppKit" in whatever
  store is open; the "scratch stores only" rule is a comment, not a check; titles are copies of SampleDocuments seeds. [hidden]
- MainWindowController.swift:425-426 — hand-rolled MIME from extension and `try! Data(contentsOf:)`; the same mapping
  exists via UTType in CompletionController.swift:130-131, BitTextView+Mac.swift:668-670, iOS EditorViewController.swift:909,
  and hand-rolled again in AppServices.swift:39. [hidden]
- MainWindowController.swift:209-219, 299-301 — callers set `pageId = nil` before `open(_:recordHistory: false)` to get past
  the `id != location` guard at 117: a call-order convention. [hidden]
- MainWindowController.swift:102-128, 183-195 — window title/subtitle is set in `open` for places and in `pageChanged` for
  pages; the subtitle "path or Journal" label is copied at 191-192, QuickOpenController.swift:232, :402,
  AppServices.swift:367 and iOS Sheets.swift:34 (two of them via `App.store.ancestors`, three via `PageTree.path`). [hidden]
- MainWindowController.swift:252, 262 + CompletionController.swift:76-77 + iOS EditorViewController.swift:480 — "where does a
  new page go" rules differ per caller (note||collection / note only / note's parent) with no shared definition. [hidden]
- MainWindowController.swift:25, 49-51 — `searchAccessory` stored and exposed, never read anywhere. [surplus]
- MainWindowController.swift:323 — `isSidebarVisible` unused (grep). [surplus]
- MainWindowController.swift:471, 530-537 — `searchItemID` is never in the default/allowed identifiers: dead toolbar case. [surplus]
- MainWindowController.swift:322 + PagePopovers.swift:41, 78, 200 — the Aa popover holds the window controller to read and
  toggle focus mode; EditorViewController.showSettings (313) takes a `MainWindowController` just to pass it through. [needless]

**Sidebar**
- SidebarViewController.swift:33, 40, 329 — `Item.Kind.daily` is never constructed since the journal stream (M5-9);
  `journal.children = []` (128) and the `clicked(_:)` no-op with a stale "disclosure still lists recent days" comment
  (344-346) are M1-19 leftovers. [surplus]
- SidebarViewController.swift:214-219 duplicates 229-234 (place → row key `"journal"/"tasks"`), and cache keys
  `"today"/"tasks"/"journal"` are string literals at 101, 110, 123-129, 216, 230. [hidden]
- SidebarViewController.swift:221 — `let summary = tree.all[id]` unused. [surplus]
- SidebarViewController.swift:353 — `makeCell(_:image:)` ignores `image`. [surplus]
- SidebarViewController.swift:282, 288, 403 — "persist expanded keys" written three times. [surplus]
- SidebarViewController.swift:411, 434-437 — `clickedPageId` is read by six MainWindowController actions (252, 262, 271,
  288, 310, 341) and cleared on the next run-loop turn after the menu closes; menu actions must run before that turn. [hidden]
- SidebarViewController.swift:97-116 — Today/Tasks counts duplicate the iOS Library's agenda observation
  (LibraryViewController.swift:85-91) with a different metric (Mac: unchecked count; iOS: checked/total). [hidden]

**Open Quickly, Trash, export**
- QuickOpenController.swift:247-433 — the file also holds `TrashWindowController` and `MarkdownExportFlow`, unrelated to
  Open Quickly. [needless]
- QuickOpenController.swift:142-162 vs iOS Sheets.swift:85-92 — fuzzy-title top 10 + FTS dedupe copied; empty query
  differs (Mac: recents + newest daily + pinned, 20; iOS: recents, 15); iOS debounces FTS by 0.12 s, Mac runs FTS on
  every keystroke. [hidden]
- QuickOpenController.swift:303, 386 — 30-day retention hardcoded twice; also iOS Sheets.swift:262 and
  `Store.purgeTrash(olderThan: 30)` (BitKit Store.swift:413). [hidden]

**Completion**
- CompletionController.swift:35, 76 — finds the current page through `textView.window?.windowController as? MainWindowController`.
  In the journal (JournalViewController.swift:331 reuses this controller) `MainWindowController.pageId` is nil
  (MainWindowController.swift:107), so a journal day's `[[` list can offer that day itself and "Create" gets no parent;
  iOS journal excludes the cell's page (iOS JournalViewController.swift:355). [needless][hidden]
- CompletionController.swift:64-90 — the accept flow (slash → `slashEdit` + pickers; else parent, `insertion`, bounds check,
  `TextEdit`) is copied in iOS EditorViewController.swift:472-489, JournalViewController.swift:371-387 and
  CollectionViewController.swift:~480-495; the iOS journal/collection copies silently skip the /image and /collection pickers. [hidden]
- CompletionController.swift:94-116 vs iOS EditorViewController.swift:872-886 — /collection picker copied (empty-state text
  differs: "No collections yet (File ▸ New Collection)" vs "No collections yet."). [hidden]
- CompletionController.swift:119-137 — /image MIME detection: Mac skips files with no UTType, iOS falls back to
  octet-stream (EditorViewController.swift:909); BitTextView+Mac.swift:668 has a third version. [hidden]
- CompletionController.swift:433-444 — `MenuAction` is a byte-for-byte copy of BitTextKit's internal `MenuClosure`
  (TableView+Mac.swift:635-646). [surplus]
- CompletionController.swift:421-430 — orphaned doc line (421 belongs to `menuWidth`), and `menuWidth` re-adds
  `6 + 18 + 6` instead of `menuTextOffset`; the same 6/18 are constraints at 373, 390. [hidden]
- CompletionController.swift:315 vs 265 — row radius `12 - inset` repeats the panel's literal 12. [hidden]
- CompletionController.swift:151 — `show(at location:)` ignores `location`. [surplus]

**Aa popover / icon picker**
- PagePopovers.swift:121, 219-222 vs iOS Sheets.swift:376-383 — share-mode index ↔ `ShareSetting.Mode` mapping and the
  "Off/Snapshot/Live" titles copied. [hidden]
- PagePopovers.swift:187-197, EditorViewController.swift:335-344, iOS Sheets.swift:393-397, 632-640 — every font/width
  change re-reads the other field because `Store.setSettings(id, font:, width:)` takes both; four copies. [needless]
- PagePopovers.swift:245 — "bit.ij5.dev/s/…" hardcoded while `ShareService.url` follows `SyncController.server`
  (`-BitServer`); wrong text against a dev server. [hidden]
- PagePopovers.swift:37 — "Share link joins in M4" is stale (share is below). PagePopovers.swift:167-171 `separator2()`
  next to an inline separator (83-84). [surplus]

**Print / PDF**
- PDFExport.swift:233-238 vs iOS PDFExport.swift:168-172 — "remember template, drop the font if it's the page default"
  copied. Page-count string copied (223 vs iOS 161). [hidden]
- PDFExport.swift:27, 39 vs iOS PDFExport.swift:25 — Mac keeps a font per template, iPhone one font for all; cache key
  includes the font always on Mac (29), only for font templates on iPhone (30). Same choice, two models. [hidden]
- PDFExport.swift:257 — export file name is the *window title* ("Daily Template", "bit"…), iPhone uses the page title with
  `/`→`-` (iOS PDFExport.swift:173). [hidden]
- PDFExport.swift:38 — `pageFont` is an alias of `font`. [surplus]
- PDFExport.swift:105-107 — comment says each segment is drawn in its own face; the code only re-sets the labels the
  initializer already set (28). [surplus]

**Editor (non-footer)**
- EditorViewController.swift:435, 443 — `EditorDocumentView.topOffset` never set (always 0). [surplus]
- EditorViewController.swift:109-119, 409-424 — `loadDetached` (bench) and `placeCaret` (screenshots) are test API on the
  production editor; `loadDetached` reaches into the footer. [needless]
- EditorViewController.swift:381-390 — `exportPDF`/`printPage` identical but for the action. [surplus]

**Bench**
- MacBench.swift:128-157 — reaches into `JournalViewController.table`, `.rows` (and pattern-matches `Row.day`) and
  `.scrollView`; `table` is internal only for this. [needless]
- MacBench.swift:87-103, 136-154, 176-196 — the same scroll-sweep loop three times (and twice more in IOSBench.swift:64-76,
  358-371). [surplus]
- MacBench.swift:682-715 vs IOSBench.swift:269-300 — `FrameDriver` and `LongText` duplicated per app (LongText
  identical); `round1` = iOS `r1`. [surplus]
- MacBench.swift:526-528 — `twoSet` and `threeSet` are identical arrays though the comment says the strings differ. [surplus]
- MacBench.swift:535-543, 617-622 + IOSBench.swift:221-226 — IME scenarios locate needles ("**quiet**", "[[Craft",
  "|p:01JD8Y2K]]", "@2026-11-29", "## What", "조용하다*") in `SampleDocuments.editorSample`; editing the sample breaks
  them silently (range NSNotFound → crash/garbage). [hidden]
- MacBench.swift:77 + AppServices.swift:50-51 — "Big collection" title is the handshake between seeding and bench. [hidden]
- Shared/LaunchOptions.swift:34-77 — `benchLog`, `BenchReport`, `FrameStats` live in the LaunchOptions file. [needless]

**Misc**
- Snapshot.swift:3 — doc says it "renders … and quits"; it doesn't (quitting is `BitQuitAfterSnapshot`). [surplus]

## 3. Special cases

- AppDelegate.swift:37-46 — `-BitTripTextKit1` self-test (touch `layoutManager`, log, quit) in the app delegate. Needed as a
  guard test, but belongs with the other launch hooks; undocumented.
- AppDelegate.swift:63 — `-BitBackground` skips `NSApp.activate()`: needed for tests that must not steal focus (tools/bench-typing.sh).
- AppDelegate.swift:64-70 — `BIT_DEBUG_LAYOUT` env var + `Task.sleep(1 s)`: a one-off layout dump; not referenced anywhere. Removable.
- AppDelegate.swift:80, 89, 100, 103, 119, 126, 136 — fixed sleeps (500/1500/1200+900/900/900+900 ms) waiting for layout
  before screenshots/reports. Test-only; a single "after first layout" hook would replace them.
- AppDelegate.swift:94, 114, 151, 158 — early `return`s make flags mutually exclusive in an undocumented order (§2).
- MainWindowController.swift:363, 386-393, 402 — sleeps inside `showForScreenshot` self-tests (newpage, emptycaret, spelling). Test-only.
- MainWindowController.swift:495, 507, 519 — `DispatchQueue.main.async { updateToolbar() }` after creating each toolbar item
  (items are created during toolbar setup, before the weak refs exist). Needed; one deferred call would do.
- MainWindowController.swift:580-586 — `align` retries on the next turn until the footer has a window (M1-13: never change
  constraints during layout). Deliberate.
- SidebarViewController.swift:173-184 — geometry report deferred a turn (M1-13). Deliberate.
- SidebarViewController.swift:436 — clear `clickedPageId` on the next turn (menu actions run after close). Needed, but see §2.
- SidebarViewController.swift:122, 489 — no reload during inline rename, catch up after. Needed.
- CompletionController.swift:165 — reposition once more on the next turn (the edit may still move the line; M2-3). Deliberate.
- CompletionController.swift:17, 80-82 — `accepting` flag ignores completion changes while an async insertion runs. Needed.
- PagePopovers.swift:364 — `selectCurrentSymbol` on the next turn (collection view not laid out yet). Needed.
- QuickOpenController.swift:222 — close on resign key. Needed.
- MainWindowController.swift:84 / EditorViewController.swift:23, 328-338 — `-BitFont` default theme. Test-only special case in
  production code; could be applied by the launch hook to new windows.
- Snapshot.swift:8-11 — PDF-path rendering because layer contents are in the window server on macOS 27 (external fact; keep).
- EditMenuCleaner.swift — Writing Tools stripping (PLAN M0-8). Deliberate.
- EditorViewController.swift:216, 223; PDFExport.swift:260; Snapshot.swift:27; SidebarViewController.swift:404, 445, 485;
  QuickOpenController.swift:364, 377; PagePopovers.swift:190, 196, 235 — `try?` on file writes and store mutations: a
  failed CSV/PDF write or a failed move/rename/restore is silent. The PDF/CSV writes are real user-visible failures.
- QuickOpenController.swift:424 — `try? removeItem` before move (fine: absence is expected).
- MacBench.swift:635, 638, 673 — sleeps between synthetic key events / frames. Test-only.

## 4. Fix ideas

1. **One launch-hook module.** Parse every flag once into `LaunchOptions` (Shared; nonisolated struct so `App.store` can
   use it too), and move `runLaunchTasks`, `MainWindowController.showForScreenshot`, `EditorViewController.placeCaret`,
   the TextKit1 trip test, `BIT_DEBUG_LAYOUT`, `-BitExportMarkdown` and `Snapshot` into `Apps/Mac/LaunchHooks.swift`
   with an explicit `enum Task { snapshot, show(String), exportMarkdown, exportPDF, bench }` decided in one place.
   Removes the four `BitShow` reads, the `-BitFont` path through MWC/EditorVC (`defaultTheme`, `setFont`), the stray
   UserDefaults reads, and documents the combinations. iOS gets the same `LaunchOptions` and moves its bench entry out
   of `EditorViewController.viewDidLoad`; sync-off-while-benchmarking becomes one shared rule.
2. **A `Place` type** (`.page(id) / .journal / .tasks`, with the `":journal"` string codec) owned by Shared; used by
   MWC history/restoration, ContentController, Sidebar row keys, `App.launchPage`, WindowRestorer. Kills prefix parsing
   and the duplicated reveal/selectRow branches.
3. **Shared page vocabulary**: `PageSummary.locationLabel(in: PageTree)` ("Journal" or path), `PageWidth.title`,
   `ShareSetting.Mode` option list (titles + index), `Trash.retentionDays` (BitKit, used by `purgeTrash` and both UIs),
   `ShareService.displayHost`, `Pages.newPageParent(for:)`. Removes 5 path-label copies, 3 width labelings, 2 share
   mappings, 4 "30 days".
4. **Completion acceptance in Shared**: `Completion.accept(item, trigger:, in textView:, context: CompletionContext)` where
   the context is `(pageId, parentId, pickImage, pickCollection)` supplied by the owner (editor, journal cell, collection
   screen). The Mac controller then only does the panel; it no longer looks up `MainWindowController` (fixes the journal
   exclusion), and the four accept copies collapse. The /collection picker can be a `CollectionSupport.MenuItem` list
   rendered by the existing `nsMenu`/`uiMenu`; `MenuAction` goes (make `MenuClosure` public). A shared
   `AttachmentServices.mime(for url:)` replaces the five MIME mappings.
5. **Search in Shared**: `PageSearch.results(query:, tree:)` (fuzzy top 10 + FTS dedupe, empty-query policy as a parameter);
   QuickOpen and iOS search call it (keep each platform's empty-query list and iOS debounce exactly).
6. **Print model in Shared**: a `PrintSession` value (pageId, markdown, page font, per-template font choice, cache key,
   `storedChoice`, `fileName`, page-count label) used by both sheets; views stay native. Decide one font model only if
   the user agrees (behavior today differs; keep both until then).
7. **Settings writes**: a Shared `PageSettings.set(font:)` / `set(width:)` that reads the other field (or BitKit
   `setFont`/`setWidth` writing the same op fields) replaces four copies; the Aa popover gets a `focusMode: (get, toggle)`
   closure pair instead of the window controller.
8. **Bench scaffolding in Shared** (`#if os`): `FrameDriver`, `LongText`, `round1`, a `sweep(step:, scroll:)` helper and the
   IME scenario table (with needles asserted to exist). JournalViewController exposes one `benchTarget` (scroll view +
   day count) instead of `table`/`rows`.
9. **File hygiene**: TrashWindowController and MarkdownExportFlow to their own files; delete dead code (`searchItemID`
   case, `searchAccessory`, `isSidebarVisible`, `Item.Kind.daily`, `clicked(_:)`, `topOffset`, `pageFont`, unused params,
   `twoSet/threeSet` duplicate); install attachment/collection hooks explicitly in `applicationWillFinishLaunching`
   (before restoration) rather than inside `installMathRenderer`; save through `ContentController.saveNow()` (both
   children) on terminate/resign.

## 5. Comments

About 300 comment lines in the area; roughly 30 only restate the code. Representative:
- CompletionController.swift:59 `// wraps around` (on the modulo).
- QuickOpenController.swift:242 `/// A borderless panel that can take key focus` (on `canBecomeKey = true`).
- AppDelegate.swift:182 `/// The frontmost bit window (or a new one).`
- SidebarViewController.swift:493 `/// A sidebar row: symbol, title and an optional trailing count`.
- QuickOpenController.swift:59 `// Spotlight's query line: a magnifier and a large borderless field.`
Wrong/stale (fix, don't count as restating): Snapshot.swift:3 ("and quits"), PDFExport.swift:105, MacBench.swift:527,
PagePopovers.swift:37, SidebarViewController.swift:345, AppDelegate.swift:116 (missing script), CompletionController.swift:421.
Comments citing PLAN rows, macOS 27 behavior (Snapshot, EditMenuCleaner, M1-13 layout recursion, M2-3 placement) are worth keeping.

## 6. Tests

No tests in this area (Apps/Mac has no test target). Self-tests live as launch hooks instead: `-BitTripTextKit1`,
`-BitShow cursors|hits|emptycaret|spelling|tabletest`, `-BitBench menus` — they print logs; nothing asserts.
