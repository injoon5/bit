# 7 — iOS shell (editor, sheets, library, app delegate, bench, look, PDF), Apps/Shared, project.yml, Server

Paths are relative to the repo root. "Mac" = `Apps/Mac`, other iOS files (Journal, Collection, Tasks, PageChildren, Properties) belong to other surveys and are cited only as the other end of a copy.

## 1. Map

**Apps/Shared** (compiled into both apps)
- `LaunchOptions.swift` — `struct LaunchOptions { page, database, seed, font, appearance, bench: Set<String>, quitAfterBench, exportPDF; static let current }` (8 of the ~24 `-Bit…` flags); `benchLog(_:)`, `BenchReport { set(_:_:), emit() }`, `FrameStats { intervals, expected, summary }`. Main-actor (app default isolation). Users: both AppDelegates, iOS `EditorViewController`, `IOSBench`, `MacBench`, `SyncController`, `TokenStore`, `PDFRendering`, `App`.
- `AppServices.swift` — `enum App { nonisolated static let store: Store; static func prepare() async; static func launchPage() async -> String? }` (reads 7 seed/demo flags directly); `RecentPages { ids, touch(_:) }` (defaults `BitRecentPages`, 40); `PageTree(_ summaries:)` with `all, roots, pinned, journal, rowCounts, ancestors(of:), path(of:), childCount(of:)`; `PageSummary/Page.tint`, `IconColor.platformColor/name`; `final class PageSession(pageId:textView:touchRecent:)` with `textChanged(), save(), saveAndWait(), revert(to:), close(), pageChanged`; `CompletionItem`, `enum Completion { createItem(for:), items(for:excluding:), supportsImages, slashEdit(_:trigger:textView:), insertion(for:trigger:parentId:) async, link(id:title:) }`; `Export.zip(pages:rootId:name:)`, `Export.allName`; `RevisionLabels.title/detail`. Users: everything in both apps (PageSession: iOS Editor/Journal/Collection, Mac Editor; Completion: iOS Editor/Journal/Collection, Mac CompletionController; PageTree: iOS Library/Sheets/PageChildren, Mac Sidebar/QuickOpen).
- `AttachmentServices.swift` — `install()` (sets `Attachments.info/load` AND `CollectionSupport.store/firstWeekday`), `sha(_:)`, `info(_:)` (starts a download as a side effect via `SyncController.shared.engine`), `load(_:maxPixel:)`, `store(_:mime:name:) async -> String?`, `namedFile(_:)`, `printRoot(for:)`. Users: iOS Editor/Journal, Mac Editor/CompletionController, `ShareService`, `PDFRendering`.
- `PDFRendering.swift` — `typealias PlatformImage`; `enum PDFRendering { fontURLs, choice(for:), font(_:pageFont:), options(for:choice:pageFont:), installMathRenderer() (also calls AttachmentServices.install()), render(markdown:options:) async throws -> Result, thumbnail(_:width:), runFromLaunchArgument(font:) }`. Users: both AppDelegates, both PDFExport files, iOS Editor.
- `ShareService.swift` — `@MainActor ShareService.shared { url(_:), start(), flushNow(), publish(_:), setMode(_:for:), setSlug(_:for:) }`, `nonisolated static render(_:slug:)`, `mathSVG(_:display:)`. `start()` sleeps 4 s then handles `-BitSharePage`. Users: both AppDelegates, `SyncController` (iOS background), iOS `Sheets`, Mac `PagePopovers`.
- `SyncController.swift` — `SyncController.shared { server, serverURL (BitServer), credentials, engine, onChange (single slot), launch() (BitDevSignIn, BitSyncLog), start(), stop(), reconnect(), willEnterForeground/didEnterBackground/backgroundRefresh (iOS), holdActivityWhileUnsent (Mac), signIn(), signOut(), transport() }`; `enum TokenStore { load/save/delete(server:) }` (Keychain, or `meta` when `-BitDatabase`). Users: both AppDelegates, `SyncSettings`, `ShareService`, `AttachmentServices`, iOS Sheets, Mac PagePopovers.
- `SyncSettings.swift` — `SyncSettingsModel` (overwrites `SyncController.shared.onChange`), `ASWebAuthenticationSessionErrorLike` (+ NSError conformance), `enum JournalSettings { weekStartKey "BitWeekStart", firstWeekday, openTemplate }`, SwiftUI `SyncSettingsView` (Journal + Sync + Devices). Users: iOS Library (sheet + template observer), Mac AppDelegate (window + template observer), Journal/Collection screens (`firstWeekday`).

**Apps/iOS (this survey's part)**
- `AppDelegate.swift` — `AppDelegate` (math/attachments install, BGAppRefresh `dev.ij5.bit.refresh`, `scheduleRefresh()`); `SceneDelegate` (window, appearance flag, Library root, `App.prepare`, sync start unless benching, bench/export routing, quick actions, restoration of the top editor, `-BitShow` screenshot hooks, save-on-background via `.bitSaveNow`); `Notification.Name.bitSaveNow` (observed by Editor, Journal, Collection); `enum Settings { openToToday }` (`BitOpenToToday`, used by Library).
- `EditorViewController.swift` — `EditorViewController(pageId:textOnly:)` with `pageId`, `textView`, `startEditingTitle`, `startLine`; wires text-view callbacks, `FormattingBar`, properties grid, subpages list, footer, ⋯/Aa bar items, Revert To, completion (`BitTextViewCompletionDelegate`), photo/file/collection pickers; starts `IOSBench` / PDF export from `viewDidLoad`. `FormattingBar` (`height`, `textView`, `onPick`, `onAttach`, `showsAttach`, `show(suggestions:create:)`; used by Journal, Collection). `PageFooterView` (footer, other survey). `PreviewSource` (QL data source, used by Journal).
- `Sheets.swift` — `SearchResultsViewController(onOpen:)` (Library's search), `PageActions.menu(for:from:sourceView:onNewSubpage:onDeleted:extra:)` (Library, Editor, PageChildren), `PagePreviewController(pageId:)` (Library, PageChildren), `MovePageSheet`, `TrashViewController`, `FittingSheet` + `UIViewController.presentFitting(_:)` (Editor, Properties, Collection, Journal), `PageSettingsSheet(pageId:text:)` (Aa: font tiles, width, share card, counts), `IconPickerSheet`, `ShareExport.markdown(rootId:name:from:sourceView:sourceItem:)`.
- `LibraryViewController.swift` — Library home (Today/Tasks/Journal rows, Pinned, Recent cards, Pages outline with drag-reorder); `open(_:animated:)` (also decodes `:journal`/`:tasks`), `openToday()`, `openJournal()`, `openTasks()`, `openDetachedForBench()`, `newPage(parent:)`, `showSettings()`, `showForScreenshot(_:)` (reads `BitQuery`). `RecentCardCell`, `UIFont.withWeight(_:)` (used in 8 places across files), `TasksLeftView`, `RingView`. Users: SceneDelegate, JournalBench.
- `IOSBench.swift` — `IOSBench(editor:).run(_:)` (`open, scroll, caret, ime, pagescroll`), `FrameDriver` (CADisplayLink → async), `LongText`, `JournalBench(library:).run()` (`journal`; reads `JournalViewController.onFirstLayout/scrollView`). Users: Editor, SceneDelegate.
- `BitLook.swift` — `BitLook { bodySize 17, bodyLineHeight, bulletSlot, bulletRadius, textMargin 20, taskBox(checked:size:), dueWords(_:today:) }`, `BulletDotView`. Users: footer, Tasks, Journal, PageChildren.
- `PDFExport.swift` — `PDFExport.run(pageId:markdown:font:from:)` → `PrintPickerController` (live thumbnails, Font control, Share PDF…), private `TemplateCell`, private `UIFont.withTraits`. User: Editor ⋯ menu.

**project.yml** — XcodeGen: `BitMac` (Apps/Mac + Apps/Shared) and `BitiOS` (Apps/iOS + Apps/Shared), both MainActor default isolation; iOS Info.plist properties (BG task id, 120 Hz, multiple scenes, local networking).

**Server/src** (Worker + one Durable Object; **no tests**, only `tsc --noEmit`)
- `access.ts` — `verifyAccessJWT(token, teamDomain, aud)` with a 10-minute JWKS cache. User: `index.ts` sign-in.
- `validate.ts` — `Op`, `MAX_OPS_PER_PUSH`, `PAGE_FIELDS` / `REVISION_FIELDS` / `props.<key>` validators (unknown fields stripped), `SLUG`, `FEATURES`, `invalid(op)`.
- `index.ts` — `Vault` DO (ops log, LWW snapshot `fold`, devices, shares, compaction, daily R2 backup, blob GC, share GC via `alarm()`), Worker routes (`/api/health`, `/api/auth/device`, `/api/sync|ops|snapshot`, `/api/devices`, `/api/blobs/<sha>`, `/api/share/<slug>`, `/api/stats`, `/api/backup`, public `/s/<slug>[/b/<sha>]`).

**Launch flags read in Apps/iOS and Apps/Shared** (LO = through `LaunchOptions`, UD = `UserDefaults.standard` directly)

| Flag | Read at | How |
|---|---|---|
| `-BitPage` | LaunchOptions.swift:22 → AppServices.swift:63 | LO |
| `-BitDatabase` | LaunchOptions.swift:23 → SyncController.swift:86, :269; **and** AppServices.swift:16 | LO **and** UD (parsed twice, differently) |
| `-BitSeed` | LaunchOptions.swift:24 → AppServices.swift:28 | LO |
| `-BitFont` | LaunchOptions.swift:25 → EditorViewController.swift:145, :153 | LO |
| `-BitAppearance` | LaunchOptions.swift:26 → AppDelegate.swift:49 | LO |
| `-BitBench` | LaunchOptions.swift:27 → AppDelegate.swift:68/70/75, EditorViewController.swift:155-158 (→ IOSBench.swift:18-22) | LO |
| `-BitQuitAfterBench` | LaunchOptions.swift:28 — never read on iOS (Mac AppDelegate.swift:163 only) | LO |
| `-BitExportPDF` | LaunchOptions.swift:29 → AppDelegate.swift:75, EditorViewController.swift:152, PDFRendering.swift:112 | LO |
| `-BitTemplate` | PDFRendering.swift:113 | UD |
| `-BitSeedExtra` | AppServices.swift:29 | UD |
| `-BitDemo`, `-BitDemoPhotos`, `-BitDemoPDF` | AppServices.swift:34, :35, :42 | UD |
| `-BitSeedCollection` | AppServices.swift:49; CollectionViewController.swift:56 (as a "benchmarking" switch) | UD ×2 |
| `-BitSeedJournal` | AppServices.swift:54 | UD |
| `-BitServer` | SyncController.swift:41 | UD (also a persistent default) |
| `-BitDevSignIn` | SyncController.swift:62 | UD |
| `-BitSyncLog` | SyncController.swift:84 | UD |
| `-BitSharePage` | ShareService.swift:39 | UD |
| `-BitShow` | AppDelegate.swift:88, :97 (→ PropertiesViews.swift:96, LibraryViewController.swift:455) | UD |
| `-BitQuery` | LibraryViewController.swift:459 | UD |
| `-BitCollectionKind`, `-BitDelayImages` | BitTextKit CollectionSupport.swift:33, Attachments.swift:106 (apply to iOS too) | UD, inside the package |

Persistent per-device defaults in the same `Bit…` namespace (not flags): `BitRecentPages` (AppServices.swift:74), `BitOpenToToday` (AppDelegate.swift:176), `BitLibraryExpanded` (LibraryViewController.swift:26, :358), `BitWeekStart` (SyncSettings.swift:80), `BitCollectionView.<id>` (CollectionSupport.swift:23). 8 flags go through `LaunchOptions`, 16 do not.

## 2. Problems

**Launch options / app start**
- `Apps/Shared/AppServices.swift:16` — `-BitDatabase` is parsed here (relative path → tmp/) and again as a raw string in `LaunchOptions.database`; `SyncController.swift:86` builds the sync log path from the raw string, so a relative `-BitDatabase x.sqlite` puts the store in tmp/ but the `.synclog` relative to the (nonexistent) working directory. Comment at :14 says the duplicate exists because `LaunchOptions` is main-actor. [hidden]
- `Apps/Shared/LaunchOptions.swift:8-31` — holds 8 flags; 16 others are read with `UserDefaults` deep inside general code (AppServices.swift:29-54, SyncController.swift:41/62/84, ShareService.swift:39, PDFRendering.swift:113, LibraryViewController.swift:459, AppDelegate.swift:88/97, CollectionViewController.swift:56); there is no single list of what the app reacts to. [hidden]
- `Apps/Shared/LaunchOptions.swift:28` — `quitAfterBench` is ignored on iOS (only Mac AppDelegate.swift:163). [surplus on iOS]
- `Apps/iOS/AppDelegate.swift:75` + `Apps/iOS/EditorViewController.swift:151-160` — the bench/PDF-export launch is split: the scene delegate pushes a detached editor, and *any* `EditorViewController.viewDidLoad` then starts `IOSBench` / `runFromLaunchArgument` when the flag is set (a second editor pushed during a bench would start a second bench). Mac does both in one place (Mac AppDelegate.swift:153-165). [hidden] [needless]
- `Apps/iOS/EditorViewController.swift:145` — `-BitFont` override applied inside the production editor's `viewDidLoad`; Mac does the same at MainWindowController.swift:84. [hidden]
- `Apps/iOS/AppDelegate.swift:68` — iOS skips `SyncController.launch()`/`ShareService.start()` while benching; Mac always starts them (Mac AppDelegate.swift:49). Same flag, different side effects per app. [hidden]
- `Apps/iOS/AppDelegate.swift:49-53` vs `Apps/Mac/AppDelegate.swift:25-29` — appearance switch copied with platform API swapped; `-BitShow` handling copied with different delays (iOS 900/700 ms, Mac 1200/900 ms) and a recursive view search at AppDelegate.swift:91-95. [hidden]
- `Apps/iOS/AppDelegate.swift:45-101` — process-wide launch work (`App.prepare()` seeding + `purgeTrash`, `SyncController.launch()`, `installQuickActions()`) runs in `scene(_:willConnectTo:)`, while `project.yml:88` enables multiple scenes and `TARGETED_DEVICE_FAMILY: "1,2"`: a second iPad window reruns seeding, purge and `launch()` (a second `NWPathMonitor`, a second dev sign-in). [hidden]
- `Apps/Shared/AppServices.swift:66` / `Apps/iOS/LibraryViewController.swift:415-416` / `Apps/Mac/ContentController.swift:10-11` — the pseudo page ids `":journal"` / `":tasks"` are string literals in three files (Mac has constants, iOS and Shared don't). [hidden]
- `Apps/Shared/PDFRendering.swift:113` — `-BitTemplate` defaults to `"essay"`, which is not a `PrintTemplate` case any more (`simple, report, speech, letter, handout`), so the default silently becomes `.simple`; doc at :109 still says `essay|…`. [surplus]
- `Apps/iOS/LibraryViewController.swift:454` — doc says `-BitShow search|journal|context|icon`; the switch handles `search, journal, tasks`. [surplus]
- `Apps/Shared/LaunchOptions.swift:39-40` — says results print as one line `BITBENCH {...}`; `emit()` prints a `BITBENCH-BEGIN/END` block and writes `bit-bench.json`. [surplus]

**Install order / globals**
- `Apps/Shared/PDFRendering.swift:63-64` — `installMathRenderer()` also calls `AttachmentServices.install()`, which (AttachmentServices.swift:11-16) sets `Attachments.info/load` **and** `CollectionSupport.store` and `CollectionSupport.firstWeekday`; both AppDelegates call only `installMathRenderer()`, so collections and attachments work only because of a call named after math. [hidden] [needless]
- `Apps/Shared/SyncController.swift:49` + `Apps/Shared/SyncSettings.swift:16` — `onChange` is a single closure slot owned by the settings model (each new `SyncSettingsModel` overwrites it); `ShareService` can't subscribe and instead sleeps 4 s (ShareService.swift:35) hoping sign-in finished. [hidden]
- `Apps/Shared/AttachmentServices.swift:27-33` — a read (`info`) starts a network download through `SyncController.shared.engine` and posts `Attachments.didLoad`; the renderer that asks for info doesn't know it triggers sync. [hidden]
- `Apps/iOS/AppDelegate.swift:152-154` — save-on-background relies on posting `.bitSaveNow` (observers: Editor :147, Journal, Collection) then `DispatchQueue.main.async` before `didEnterBackground()`; `PageSession.save()` (AppServices.swift:246) writes in an unstructured `Task`, so the "after the editors' saves" ordering in the comment isn't guaranteed. [hidden]

**Copies inside Apps/Shared and with the apps**
- `Apps/Shared/PDFRendering.swift:65-73` vs `Apps/Shared/ShareService.swift:124-130` — the NewCM font filter and the Typst math preamble are written twice (differ: margins/fill and `top-edge: "bounds"` vs `"ascender"`). [hidden]
- `Apps/Shared/ShareService.swift:25, :105, :111, :113, :116` — the share URL layout (`s/<slug>`, `s/<slug>/b/<sha>`) is composed five times, mirroring the server routes `Server/src/index.ts:675, :695` and R2 layout `share/<slug>/b/<sha>` (index.ts:626, :654). [hidden]
- `Apps/Shared/ShareService.swift:65` — `reconcile(_ pages:)` ignores its argument; `latest` (:50) exists only to feed it. [surplus]
- `Apps/Shared/SyncController.swift:35` — `defaultServer` is unused; `serverURL` (:41) repeats the literal. [surplus]
- `Apps/Shared/SyncController.swift:103-106` — `stop()` has no caller anywhere. [surplus]
- `Apps/Shared/SyncController.swift:203-204` — builds `api/auth/device?name=&redirect=bit://auth` by hand; BitKit `SyncSocket.swift:209-210` builds the same route for dev sign-in; server default redirect `index.ts:565`. [hidden]
- `Apps/Shared/AppServices.swift:240-257` — `save()` and `saveAndWait()` repeat the same guard/normalize/`lastSaved` block (and normalize the full body twice per save). [surplus]
- `Apps/Shared/AppServices.swift:244-246` — `lastSaved` is set before `updateBody` runs under `try?`; a failed write is never retried or reported, and the editor believes it saved. [hidden]
- `Apps/Shared/AppServices.swift:322-327` vs `:370-372` — two "create page" rows with different titles ("Create “q”"/"New Page" vs "Create page “q”") and different rules (always vs. only when no exact title); iOS throws away the second (EditorViewController.swift:454, Journal :357, Collection :464), Mac shows only the second. [needless]
- `Apps/Shared/AppServices.swift:378-379` — `Completion.supportsImages` is never set to false; its comment refers to M3 not having shipped. [surplus]
- `Apps/Shared/AppServices.swift:407-411` — the `[[title|p:id]]` link format (with `|`/`]]` escaping) lives in the app; BitKit writes the same format unescaped in `Store+M5.swift:403` (linkMention). [hidden]
- `Apps/Shared/AppServices.swift:142-149` — `childCount(of:)` walks the whole tree per call; the Library calls it per cell (LibraryViewController.swift:269) and reconfigures every item on every store change (:396-398). [needless]
- `Apps/Shared/AppServices.swift:138-140` + `:367` — "Journal" for daily notes else the `›` path: also at `Apps/iOS/Sheets.swift:34`, `Apps/Mac/QuickOpenController.swift:232, :402`, `Apps/Mac/MainWindowController.swift:191-192` (the Mac ones use `Store.ancestors(of:)`, a second ancestor walker, `Store.swift:493`). [hidden]
- `Apps/Shared/AttachmentServices.swift:77` vs `:97` — extension from MIME computed twice with different fallbacks (`bin` vs `png`). [hidden]
- `Apps/Shared/AttachmentServices.swift:69-71` — `store(_:mime:name:)` is a pass-through to `App.store.addBlob` that turns every failure into nil (the picked photo silently vanishes). [surplus]
- `Apps/Shared/SyncSettings.swift:77-87` — `JournalSettings` lives in the sync settings file; its `firstWeekday` reaches BitTextKit only through `AttachmentServices.install()`; the default `2` is repeated at SyncSettings.swift:84/92, CollectionSupport.swift:18, CollectionCalendar.swift:38, CalendarGrid+Mac.swift:22-23. [hidden]
- `Apps/Shared/SyncSettings.swift:72-75` — a protocol plus an extension on every `NSError` to detect a cancelled sign-in. [surplus]

**iOS editor (non-footer)**
- `Apps/iOS/EditorViewController.swift:26, :33-35` — `textOnly` is stored and never read; no caller passes it (the "Edit Text" path it served was replaced by M5-12). [surplus]
- `Apps/iOS/EditorViewController.swift:112-134` — text-view wiring (makeEmbed, openAttachment with `PreviewSource` + associated object, editTable sheet, storeAttachment) is copied verbatim in `JournalViewController.swift:393-412` and in `CollectionViewController.swift` (~:150). [hidden]
- `Apps/iOS/EditorViewController.swift:82-103, :166-176` — FormattingBar install + keyboard observers + `setBarVisible` copied in `JournalViewController.swift:310-347` (CollectionViewController lays it out by frame instead). [hidden]
- `Apps/iOS/EditorViewController.swift:450-489` — completion strip + accept copied in `JournalViewController.swift:350-387`, `CollectionViewController.swift:463-495`, and Mac `CompletionController.swift:31-90` (only the parentId and the `/image`/`/collection` follow-ups differ). [hidden]
- `Apps/iOS/EditorViewController.swift:64-72, :289-296` — "create subpage, push editor with `startEditingTitle`" twice here, again at LibraryViewController.swift:445-452, PageChildrenView.swift:105-111 (and a row variant CollectionViewController.swift:536-540). [hidden]
- `Apps/iOS/EditorViewController.swift:222-229` — `configureItems` rebuilds all bar items on every page-row change, i.e. after every 0.5 s save while typing. [needless]
- `Apps/iOS/EditorViewController.swift:356-394` vs `Apps/Mac/EditorViewController.swift:250-275` — unlinked mentions: iOS rescans on any vault change (1 s debounce) and removes a linked mention optimistically; Mac rescans only when the title changes and after a link. Same feature, two policies. [hidden]
- `Apps/iOS/EditorViewController.swift:268-278` — Revert To lists 20 versions; Mac `AppDelegate.swift:425` lists 30. [hidden]
- `Apps/iOS/EditorViewController.swift:492-498` — FormattingBar doc says "only the five things": the bar has `[[`, `#`, Task, Bold, Indent, Attach + Hide. [surplus]

**Sheets / Library**
- `Apps/iOS/Sheets.swift:85-93` vs `Apps/Mac/QuickOpenController.swift:142-158` — the same quick-open query (fuzzy top 10 + FTS deduped); the empty query differs (iOS 15 recents; Mac recents + latest journal + pinned, 20). [hidden]
- `Apps/iOS/Sheets.swift:110-112` — `onNewSubpage` is a parameter every caller fills with the same body; `extra` is a parameter for one caller (Editor). [needless]
- `Apps/iOS/Sheets.swift:114-121` vs `Apps/iOS/LibraryViewController.swift:519-546` — Pin and Move are built twice (menu and swipe); Trash has Undo on swipe but not in the menu. [hidden]
- `Apps/iOS/Sheets.swift:262` — "deleted after 30 days" text; also Mac QuickOpenController.swift:303 and the days-left math :386, against `Store.purgeTrash(olderThan: 30)` (Store.swift:413). [hidden]
- `Apps/iOS/Sheets.swift:298-300` — the Aa sheet's doc comment sits on `protocol FittingSheet` (the real one is at :327). [surplus]
- `Apps/iOS/Sheets.swift:360-390, :632-639` — font names and width titles are string literals here and in Mac `PagePopovers.swift:57-71`; selection state is kept in `UIButton.tag` and found again by comparing `accessibilityLabel` to "New York"/"SF Pro". [hidden] [needless]
- `Apps/iOS/Sheets.swift:393-396, :638-639` — `setSettings(font:width:)` needs both values, so each control re-reads the other from the store (also Mac PagePopovers.swift:190, :196). [needless]
- `Apps/iOS/Sheets.swift:609, :623` vs `Apps/Mac/PagePopovers.swift:245` — the slug rule text copied; the rule itself is `ShareSetting.isValid` (Properties.swift:366) and server `SLUG` (validate.ts:43). [hidden]
- `Apps/iOS/Sheets.swift:618-623` — throws `SyncError.server(400)` as a signal for "invalid slug", then re-checks `isValid` in the catch to pick the message. [needless]
- `Apps/iOS/LibraryViewController.swift:133-134` — the `showSettings` doc comment sits on `templateObserver`. [surplus]
- `Apps/iOS/LibraryViewController.swift:139-146` vs `:170-174` — opening the daily template written twice. [surplus]
- `Apps/iOS/LibraryViewController.swift:419, :431, :437` — "deactivate search before pushing" three times. [surplus]
- `Apps/iOS/LibraryViewController.swift:608-612` — `UIFont.withWeight` is a cross-file helper (8 uses) hidden in the Library file; `PDFExport.swift:247-251` has a private sibling `withTraits`. [hidden]

**Bench, look, PDF**
- `Apps/iOS/IOSBench.swift:297-300` — `LongText` is a verbatim copy of Mac `MacBench.swift:711-714`. [hidden]
- `Apps/iOS/IOSBench.swift:269-294` — `FrameDriver` copies Mac `MacBench.swift:682-708` (only the link creation differs). [hidden]
- `Apps/iOS/IOSBench.swift:265-266, :386` — `r1` rounding written twice in this file and as `round1` in MacBench.swift:677-678; platform string at :16 and :313; `frames(_:)` at :260 and :381. [surplus]
- `Apps/iOS/IOSBench.swift:130-139` vs `:145-153` — the caret-at-end / caret-at-start probe is written twice. [surplus]
- `Apps/iOS/IOSBench.swift:317-325` — `JournalBench` reaches into `JournalViewController.onFirstLayout` / `scrollView` (JournalViewController.swift:47, :59), bench hooks on the production class. [needless]
- `Apps/iOS/BitLook.swift:9-15, :20-55, :90-94` — copies of the editor's numbers and drawing: `bodySize 17` (EditorTheme.swift:45), line height 1.5 (EditorTheme.swift:30), bullet slot 1.25 (MarkdownStyler.swift:455, :493), bullet radius/x (BitLayoutFragment.swift:356-358), task box geometry (BitLayoutFragment.swift:360-381), `textMargin 20` (BitTextView+iOS.swift:86). Change the editor and the footer/Tasks/children drift. [hidden]
- `Apps/iOS/BitLook.swift:59-69` vs `Apps/Mac/TasksViewController.swift:281-300` — the same due-date words (Today/Tomorrow/Yesterday/weekday within 6 days/short date/with year), one with `FormatStyle`, one with `DateFormatter` templates. [hidden]
- `Apps/iOS/PDFExport.swift:168-172` vs `Apps/Mac/PDFExport.swift:233-237` — "store the font only if it differs from the page's default, then `setPrintTemplate` if changed" written twice. [hidden]

**project.yml**
- `project.yml:49-55` vs `:101-107` — product name, bundle id, versions, isolation and concurrency settings repeated per target; local-networking ATS written two ways (:65 vs :94-95). [surplus]
- `project.yml:92` — `dev.ij5.bit.refresh` must equal `AppDelegate.refreshTask` (AppDelegate.swift:7). [hidden]
- `project.yml:51/103` — `MARKETING_VERSION: "0.0.1"` doesn't reach the iOS bundle: the committed `Apps/iOS/Info.plist` hardcodes `CFBundleShortVersionString 1.0`. [hidden]
- `project.yml:86` — `CADisableMinimumFrameDurationOnPhone` exists for `FrameDriver`'s 120 Hz request (IOSBench.swift:279). [hidden]

**Server ↔ client contracts (no test pins any of them)**
- `Server/src/validate.ts:19-40` — `PAGE_FIELDS` mirrors `Page.syncFields()` (BitKit Schema.swift:226-236) and the apply switch (Store+Sync.swift:~373-387); kinds mirror `PageKind`; `PROP_TYPES` (:48) mirrors `PropType` raw values (Properties.swift:7); `REVISION_FIELDS` (:63-69) mirrors `Store.keepRevision` (Store.swift:224-225). [hidden]
- `Server/src/validate.ts:57` — `FEATURES` mirrors `SyncFeatures` (SyncSocket.swift:29-35) plus `"blobs"`, which the client checks as a bare literal outside `SyncFeatures` (SyncEngine.swift:264). [hidden]
- `Server/src/validate.ts:15` — HLC regex mirrors `HLC.description` format (SyncTypes.swift:19). [hidden]
- `Server/src/index.ts:375-376` — tombstone resurrection rule ("a full create = `kind` + `createdAt`") mirrors Store+Sync.swift:186-189. [hidden]
- `Server/src/index.ts:164, :707` — close code 4001 mirrors SyncSocket.swift:287. [hidden]
- `Server/src/index.ts:684-685` — the CSP constrains what `HTMLRenderer` may emit (inline `<style>`, `data:` fonts, images only from `/s/<slug>/b/`); nothing in BitKit says so. [hidden]

**Server internals (all refactorable byte-identically)**
- `Server/src/index.ts:641` — pageId regex duplicates `ID` in validate.ts:16 (not exported). [surplus]
- `Server/src/validate.ts:44` — `SHARE_FIELD` repeats `SLUG`'s body (:43); `index.ts:695, :722` match `[A-Za-z0-9-]{3,64}` and then also `SLUG.test`. [surplus]
- `Server/src/index.ts:223-231, :500-512, :606-613` — three copies of the R2 list-pagination loop. [surplus]
- `Server/src/index.ts:68-71` vs `:595` — hex encoding of a SHA-256 digest twice. [surplus]
- `Server/src/index.ts:428-430, :462, :468, :530` — `meta` get/upsert SQL written four times. [surplus]
- `Server/src/index.ts:208, :459, :478, :490` — `this.env as Env` though the class is `DurableObject<Env>`. [surplus]
- `Server/src/index.ts:209, :460, :479, :491, :576, :624, :674` — `!env.BLOBS` guards against a binding declared non-optional (`Env.BLOBS: R2Bucket`, :41) and always bound in wrangler.jsonc. [surplus]
- `Server/src/index.ts:14-26` — the route list omits `/api/stats`, `/api/backup` (only callable by hand; no client calls them). [surplus]
- `Server/src/index.ts:658` — stale-image cleanup lists one page (limit 1000) without the pagination loop used elsewhere. [hidden]

## 3. Special cases

- `Apps/iOS/EditorViewController.swift:156-158` — 600 ms sleep before `IOSBench`; bench hook in the production editor. Needed only for benches (M0).
- `Apps/iOS/EditorViewController.swift:145, :151-154` — `-BitFont`, `-BitExportPDF` inside the editor; test hooks.
- `Apps/iOS/AppDelegate.swift:68` — no sync while benching; deliberate for clean numbers, but Mac differs.
- `Apps/iOS/AppDelegate.swift:88-100` — `-BitShow` with 900/700 ms sleeps and a recursive view search; screenshot hooks.
- `Apps/iOS/AppDelegate.swift:135` — `DispatchQueue.main.async` to activate search after popping; needed (activation during pop is ignored).
- `Apps/iOS/AppDelegate.swift:154` — `DispatchQueue.main.async` to order sync after saves; not a real guarantee (see Problems).
- `Apps/iOS/AppDelegate.swift:83` — restored page read twice (`trashedAt == nil` and `!= nil`); harmless.
- `Apps/Shared/ShareService.swift:35` — 4 s sleep for sign-in; a workaround for the single-slot `onChange`.
- `Apps/Shared/ShareService.swift:38-46` — `-BitSharePage` test hook inside `start()`; tests on a scratch store (M4).
- `Apps/Shared/ShareService.swift:68` — 2 s Live debounce; deliberate (M4-10).
- `Apps/Shared/AppServices.swift:230-232` — Mac-only "save now when the app isn't active"; deliberate (background timers throttle).
- `Apps/Shared/AppServices.swift:234` — 0.5 s save debounce; deliberate (PLAN editor/store).
- `Apps/Shared/AppServices.swift:278-289` — 0.25 s retry while IME composes; needed (Korean IME).
- `Apps/Shared/AppServices.swift:246, :256, :262, :293` — `try?` on store writes; swallows real failures (no log).
- `Apps/Shared/AppServices.swift:28-58` — `try?` on seeding/demo; test-only, fine; `purgeTrash` failure also swallowed.
- `Apps/Shared/AppServices.swift:64` — `-BitPage` aliases `sample`/`long` hard-coded to sample titles; test hook.
- `Apps/Shared/SyncController.swift:62, :84-95` — `-BitDevSignIn`, `-BitSyncLog`; deliberate (M2-14).
- `Apps/Shared/SyncController.swift:136, :148` — 8 s flush and 20 s refresh budgets; deliberate (M2-13).
- `Apps/Shared/SyncController.swift:228` — `try?` revoke; documented best effort.
- `Apps/Shared/SyncController.swift:244-249` — `clear()` drops the engine without `stop()` on the "revoked elsewhere" path; whether the engine actor keeps its socket alive isn't visible here (plausible leak).
- `Apps/Shared/TokenStore` (`SyncController.swift:269`) — `-BitDatabase` switches the token to `meta`; deliberate (M2-14).
- `Apps/Shared/PDFRendering.swift:113, :125` — `-BitTemplate` default that never parses; fixed date `2026-11-29` for reproducible PDFs (deliberate).
- `Apps/Shared/AttachmentServices.swift:70` — `try?` on `addBlob`: a failed attach disappears silently.
- `Apps/Shared/SyncSettings.swift:74` — matches the AuthenticationServices error domain and code 1 by hand.
- `Apps/iOS/Sheets.swift:567` — 1.2 s asyncAfter for the copied checkmark; UI feedback, fine.
- `Apps/iOS/Sheets.swift:618` — throwing a fake HTTP 400 for local validation.
- `Apps/iOS/LibraryViewController.swift:66-78` — un-clipping the card row's scrollers; deliberate workaround (your note, shadow).
- `Apps/iOS/LibraryViewController.swift:331-336` — async re-apply to avoid re-entrant apply; deliberate (crash on phone).
- `Apps/iOS/LibraryViewController.swift:348-351` — failed move restores the list; deliberate.
- `Apps/iOS/LibraryViewController.swift:459` — `-BitQuery` default `"sync"` deep in `showForScreenshot`.
- `Apps/iOS/IOSBench.swift:59` (2 s), `:314` (1 s), `:330` (0.5 s), `:349` (20 000-step cap), `:47` (5 s) — bench timing; fine for benches.
- `Apps/iOS/EditorViewController.swift:126` — `objc_setAssociatedObject` to keep the QL data source alive (QL holds it weakly); needed.
- `Apps/iOS/EditorViewController.swift:908`, `PDFExport.swift:175` — `try?` read/write of picked/exported files; unreadable files are skipped silently.
- `Apps/iOS/CollectionViewController.swift:56` — `-BitSeedCollection` doubles as a "benchmarking" switch in a production view (other survey; listed for the flag table).
- `Server/src/index.ts:97` (`validate.ts`) — HLC more than a day ahead rejected; deliberate.
- `Server/src/index.ts:204-210` — 1 h share grace (M4-10); `:498` 7-day blob grace (M3); `:66` 90-day stale device; deliberate.
- `Server/src/index.ts:320-322` — `webSocketClose` echoes the close; required by the hibernation API.
- `Server/src/index.ts:554-563` — `DEV_AUTH` path and `format=json`; deliberate (M2-14, never in production).

## 4. Fix ideas

1. **One nonisolated `LaunchOptions` with every flag** (Sendable struct, `nonisolated static let current`), including `databaseURL` (the tmp/ resolution now in `App.store`), `syncLogURL`, `server`, `devSignIn`, `syncLog`, seed counts, demo inputs, `sharePage`, `show`, `query`, `template`. `App.store`, `SyncController`, `TokenStore`, `ShareService`, `PDFRendering`, the Library and the Collection screen read fields instead of `UserDefaults`. Removes the double `-BitDatabase` parse (and the synclog mismatch) and gives one list of flags. Behavior identical except the relative synclog path, which then follows the store (a bug fix in a test-only path; flag it).
2. **A shared `LaunchTasks` (Apps/Shared) for start-up**: `App.prepare()`, appearance, `-BitSharePage`, `-BitExportPDF`, bench routing, `-BitShow` dispatch, called from both AppDelegates with a small platform hook (window/appearance, "open detached editor", bench runner). On iOS, start `IOSBench` from the scene delegate right after `openDetachedForBench()` (keep the 600 ms) instead of in `EditorViewController.viewDidLoad`. Move the once-per-process work from `scene(_:willConnectTo:)` to `application(_:didFinishLaunching…)` or a `static once` guard (identical on iPhone, fixes iPad's second scene).
3. **`AppSetup.install()`** replacing `PDFRendering.installMathRenderer()` as the one call both AppDelegates make: installs attachments, math images and `CollectionSupport` hooks explicitly, in the same order. `PDFRendering` keeps only math; `JournalSettings` moves to its own file next to it.
4. **`Apps/Shared/Bench.swift`**: `benchLog`, `BenchReport`, `FrameStats`, `LongText`, `FrameDriver` (shared tick/continuation; the link comes from `CADisplayLink(target:)` or `NSView.displayLink`), `round1`, `platformDescription`, `frames(_:)`. Deletes the copies in IOSBench, JournalBench and MacBench.
5. **`Completion` owns the whole accept**: `Completion.accept(_ item, trigger:, in textView:, parentId:) async -> SlashFollowUp?` (returns `.pickImage` / `.pickCollection`) and `Completion.strip(for:excluding:) -> (suggestions, create)`. Used by the iOS editor, journal, collection screen and the Mac `CompletionController`. Removes four copies and the unused second create row (the Mac keeps calling `items`).
6. **An iOS `PageHost` helper** (one file): `wire(_ tv: BitTextView, host:)` (embed, QL, table editor, attachments), `FormattingBarController` (install, keyboard observers, `setVisible`), `createSubpage(parent:)` and `open(_ id:)` through `PageRouter`. `PageActions.menu` then builds New Subpage itself (drop `onNewSubpage`), and the Library's swipe Pin/Move reuse the menu's actions.
7. **Shared presentation rules** (Apps/Shared or BitKit): `Destination` (`:journal`, `:tasks`), `PageTree.subtitle(for:)` ("Journal" or path; also used where Mac calls `Store.ancestors`), precomputed `childCount` in `PageTree.init` (cheaper Library reconfigure), `DueWords` for iOS `BitLook.dueWords` and Mac `TaskDates.label` (check locale output of `FormatStyle` vs `DateFormatter` template before merging), `QuickOpen.results(query:tree:emptyPolicy:)`, `PageWidth.title` / `PageFont.title`, `ShareSetting.rule` text, `Store.trashDays`, `RevisionLabels.menuLimit` (decide 20 or 30: today they differ), `PDFRendering.remember(choice:pageId:pageFont:)`, `ShareService.pageURL/imagePath`, one Typst math preamble builder used by `MathImages` and `mathSVG`.
8. **Editor drawing defined once**: BitTextKit exposes the task-box / bullet drawing (`drawTaskBox(in:rect:checked:)`) and the iPhone metrics (`EditorTheme.iPhone.bodySize`, line height, bullet slot, text inset) that `BitLayoutFragment` already uses; `BitLook` reads them instead of copying numbers. Plain functions, so editor drawing cost is unchanged.
9. **`SyncController` change notifications**: a `NotificationCenter` name or a list of observers instead of the single `onChange` slot; `ShareService` reconciles on sign-in (keep the 4 s timer only if the `-BitSharePage` test depends on it). Delete `defaultServer`/`stop()`, use `defaultServer` in `serverURL`, move the auth URL to `HTTPSyncTransport` (one builder for sign-in and dev sign-in).
10. **PageSession**: one private `takeUnsaved() -> String?` used by `save` and `saveAndWait`; log (or keep `lastSaved` unchanged on) a failed `updateBody` instead of `try?`.
11. **Server** (byte-identical): export `ID` and reuse it for `pageId`; build `SHARE_FIELD` from `SLUG`; route regexes capture `[^/]+` and rely on `SLUG.test`; `listAll(bucket, prefix, each)` for the three pagination loops (and use it for the share stale list); `hex(buf)`; `metaGet/metaSet`; drop `as Env`; document `/api/stats` and `/api/backup` in the header. Keep the `!env.BLOBS` guards unless you accept removing a dead branch.
12. **Pin the cross-language contract without codegen**: a BitKit test that reads `Server/src/validate.ts` (field names in `PAGE_FIELDS`/`REVISION_FIELDS`, `FEATURES`, `PROP_TYPES`, kinds) and checks them against `Page.syncFields().keys`, `SyncFeatures.all ∪ {"blobs"}` (move `"blobs"` into `SyncFeatures`), `PropType.allCases`, `PageKind.allCases`; plus a few `ShareSetting.isValid` cases mirrored as a table the server could later test too. The server has no tests today.
13. **project.yml**: a `settingGroups` entry for the shared target settings; take `CFBundleShortVersionString` from `$(MARKETING_VERSION)` in the iOS info properties (check that nothing relies on "1.0").

## 5. Comments

Roughly 30 comments in this area only restate the code (out of ~300; most comments explain decisions, IME/TextKit/UIKit workarounds or carry "your note" history, and those stay). Representative:
- `Apps/Shared/ShareService.swift:24` — "The public URL of a slug."
- `Apps/Shared/AppServices.swift:10` — "The one store per process."
- `Apps/iOS/LibraryViewController.swift:435` — "Tasks (5-3)."
- `Apps/iOS/EditorViewController.swift:834` — "Quick Look's data source for one file."
- `Server/src/index.ts:140` — "The device id for a token, or null if unknown or revoked."

Stale or misplaced (fix, don't count): `LaunchOptions.swift:39-40` (output format), `PDFRendering.swift:109` and `:113` (`essay`), `LibraryViewController.swift:133` (doc on the wrong member), `:454` (`-BitShow` values), `Sheets.swift:298-300` (Aa doc on `FittingSheet`), `EditorViewController.swift:25` (`textOnly`), `:492-498` ("five things"), `AppServices.swift:378` (M3 not shipped), `Server/src/index.ts:14-26` (missing routes), `index.ts:235` ("/api/health-style" for `/api/stats`).

## 6. Tests

None in this area. Apps/iOS, Apps/Shared and project.yml have no tests. **Server has no tests**: `package.json` has only `typecheck` (`tsc --noEmit`); `validate.ts`, `fold`, compaction, share claim/GC and the Access check are untested, and nothing pins the field/feature lists against the Swift client (see fix idea 12).
