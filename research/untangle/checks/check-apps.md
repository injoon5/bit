# Check pass: Apps/Mac, Apps/iOS, Apps/Shared, project.yml, tools/README.md

Read-only. Every file in the three Apps folders was read in full, along with project.yml, tools/README.md and Apps/iOS/Info.plist. Comment wording was ignored because another agent is handling it.

## Ranked findings (most worth fixing first)

1. **Apps/Shared/AttachmentServices.swift:20** — The `blob:<64-hex sha>` src format is written and parsed by hand in many places: here (`sha`, :57 `"blob:\(sha)"`, :97 regex, :108), BitKit `Store/Blobs.swift:58` (writer), `Store/PageText.swift:187` (regex), and `Render/HTMLRenderer.swift:208,247` (`dropFirst(5)`). **Fix:** add one `BlobRef` to BitKit (`src(sha)`, `sha(fromSrc:)`, `shas(in:)`) and have every site use it. The markdown stays unchanged. [hidden]

2. **Apps/iOS/JournalViewController.swift:339-341, 402-404; Apps/iOS/CollectionViewController.swift:171-173; Apps/iOS/Sheets.swift:157-159** — Three screens set `textView.engine.theme` directly to apply a page's font (and the journal's `titleScale`). This skips `BitTextView.setPage(font:width:)` (BitTextView+Shared.swift:72), so `typingAttributes` are not refreshed when the font changes under a caret. It is also the "apps reach into the engine" coupling that F12 was meant to close. **Fix:** give BitTextView a `setFont(_:)` (or call `setPage` with the current width) and make `titleScale` a theme/init option, then drop the three hand-written copies. [needless] [behavior?]

3. **Apps/iOS/PropertiesViews.swift:197-208** — The "commit a typed value" rule is written three times: parse, revert on `.invalid`, `PropValue.cleared` on empty, compare with the old value, then `setValue`. The other copies are `Apps/iOS/CollectionViewController.swift:1111-1121` and BitTextKit `ValueCell+Mac.swift:158-170`. This is the same family of copies that drifted before (§1, "value-commit rules copied four times"). **Fix:** add one `CollectionSupport.commit(text:def:old:onLoosePage:row:) -> PropValue??` (nil means invalid, so the caller shows the old value) and call it from all three. [hidden]

4. **Apps/Shared/AppServices.swift:334, 383-388** — Revision reasons are bare strings. The app writes `"conflict"` and `RevisionLabels.detail` switches on `"edit"`, `"conflict"`, `"sync"` and `"restore"`, which BitKit writes as literals in `Store.swift:200,213,232` and `Store+Sync.swift:229,289`. **Fix:** add a `Revision.Reason` enum to BitKit with the same raw values (storage unchanged) and use it in `addRevision` and `RevisionLabels`. [hidden]

5. **Apps/iOS/CollectionViewController.swift:57, 192-196, 235-237** — `-BitSeedCollection` still switches benchmark logging inside the production collection screen. It is now spelled `LaunchOptions.logsCollectionTimings`, but it is the exact problem F1 listed. **Fix:** time open and relayout from `IOSBench` (an iPhone `collection` bench, as the Mac has) and remove the flag from the screen. [refactor-leftover] [special]

6. **Apps/Shared/ShareService.swift:48-56; Apps/iOS/EditorViewController.swift:87; Apps/Mac/EditorViewController.swift:23, 282-290** — Test entry points remain in production code, against F1's rule that production controllers keep none:
   - `-BitSharePage` runs inside `ShareService.start()`.
   - The iPhone editor reads `-BitFont` in `viewDidLoad`, while the Mac routes it through `LaunchHooks.configure`.
   - The Mac editor keeps `defaultTheme`/`setFont` only for `-BitFont` and the detached bench text.

   **Fix:** move the share-page action into both `LaunchHooks`, and add an iPhone `LaunchHooks.configure(editor)` that mirrors the Mac's. [refactor-leftover] [special]

7. **Apps/iOS/EditorViewController.swift:10, 23, 53, 248-255** — `pageId: String?` exists only so `LaunchHooks.swift:28` can bench an editor with no page. Because of it the editor has `PageChildrenListView(pageId: pageId ?? "")` and `pageId != nil` branches in layout. **Fix:** make `pageId` non-optional and give the bench a detached load like the Mac's `loadDetached` (or a bare text-view host). [special]

8. **Apps/Shared/PDFRendering.swift:79-87** — The math-in-Typst setup is copied in `ShareService.swift:131-139`: the `hasPrefix("NewCM")` font filter, the "New Computer Modern" / "…Math" preamble, and `$ … $` vs `$…$` for display math. **Fix:** add one `MathTypst` helper (fonts, `source(latex:display:size:edges:)`) that both the screen renderer and the share SVG call. [hidden]

9. **Apps/Shared/ShareService.swift:25, 117-125** — The share URL shape is built three times: `url(_:)` through `SyncController.shared.server`, then `render` builds `s/<slug>` and `s/<slug>/b/<sha>` again through `SyncController.serverURL`, once relative (:114) and once absolute (:125). These paths must match the Worker's routes. **Fix:** add nonisolated `ShareService.url(slug:)` and `blobURL(slug:sha:)` on `SyncController.serverURL`, and drop the instance `SyncController.server` (:38). [hidden] [surplus]

10. **Apps/iOS/AppDelegate.swift:144-146, 155, 159-162** — iPhone saving goes through a global `.bitSaveNow` notification, observed in EditorViewController:89, JournalViewController:93 and CollectionViewController:155. It relies on a call order (post, then `main.async` `didEnterBackground`, which waits on `PageSession.lastWrite`). The Mac calls `content.saveNow()` directly (Mac AppDelegate.swift:146, 155). **Fix:** have SceneDelegate walk its navigation stack and call a small `Saving` protocol (or a `PageSession` registry `saveAll()`), then call `didEnterBackground` directly. [hidden]

11. **Apps/iOS/Sheets.swift:740; Apps/Mac/MarkdownExportFlow.swift:15-16; Apps/Mac/LaunchHooks.swift:115** — Every caller of `Export.zip` fetches `App.store.pagesForExport()` itself, and two of them also apply `MarkdownExporter.fileName`. **Fix:** make the signature `Export.zip(rootId:name:)`, reading the pages and sanitizing the name inside. [hidden] [needless]

12. **Apps/Mac/PDFExport.swift:247; Apps/iOS/PDFExport.swift:167** — There are three file-name rules for exports:
    - Mac PDF: the window title, or "Untitled", unsanitized.
    - iPhone PDF: `displayTitle ?? "Page"` with only "/" replaced.
    - Markdown and CSV: `MarkdownExporter.fileName`.

    **Fix:** add `PDFRendering.fileName(pageId:)` built on `MarkdownExporter.fileName(displayTitle)` for both apps. [hidden]

13. **Apps/Mac/ContentController.swift:7; Apps/Mac/MainWindowController.swift:89-95, 105** — `ContentController.Mode` (page/journal/tasks) copies `Place` without its id, and the window maps one to the other both ways. Separately, the sidebar has two callbacks, `onOpen(String)` and `onOpenPlace(Place)` (SidebarViewController.swift:12-14), which the window wires to the same `open` (MainWindowController.swift:72-73). **Fix:** have `ContentController.show` take the place's kind (or `Place`), and give the sidebar one `onOpen: (Place) -> Void`. [surplus] [needless]

14. **Apps/Mac/MainWindowController.swift:107** — The titles and symbols for Journal, Tasks and Today are repeated as literals in several places:
    - Mac: `SidebarViewController.swift:119-124, 296-298`.
    - iPhone: `LibraryViewController.swift:243-253`, `JournalViewController.swift:55`, `TasksViewController.swift:24`, `AppDelegate.swift:102`.

    **Fix:** add `Place.title` and `Place.symbol` (plus a Today constant) in Apps/Shared. [hidden]

15. **Apps/Mac/JournalViewController.swift:15-25, 121-126** — `JournalViewController.Row` re-wraps `JournalStream.Item` one for one, adding a `JournalDay` lookup. The iPhone uses `JournalStream.Item` plus `byIso` directly. **Fix:** drop `Row` and key the table by `JournalStream.Item` with a `byIso` dictionary, as on the iPhone. [refactor-leftover] [surplus]

16. **Apps/Mac/JournalViewController.swift:105-115** — "Make today's note on start and when the day changes" (`madeToday`) is copied in `Apps/iOS/JournalViewController.swift:159-165`. **Fix:** move it into the store's journal observation (an ensure-today variant of the day-aware observe) or into a `JournalStream` helper. [hidden]

17. **Apps/Mac/MainWindowController.swift:137-139** — The date picker's week-start calendar (`Calendar.current` with `JournalSettings.firstWeekday`) is copied in `Apps/iOS/JournalViewController.swift:541-543` and missing from `DateSheet` (CollectionViewController.swift:1280). Also, `DayPickerSheet` (iOS JournalViewController.swift:530) and `DateSheet` (CollectionViewController.swift:1261) are near-identical inline-picker fitting sheets. **Fix:** add `JournalSettings.calendar` and one `DateSheet` with optional Clear, Today and bounds. [hidden] [surplus]

18. **Apps/Mac/PageFooterView.swift:9** — `mentionRows` is still per view: 20 on the Mac, 30 in `Apps/iOS/PageFooterView.swift:8`. `backlinkRows` already moved to `PageFooterModel.Content:21`. **Fix:** move it into `Content`, using `#if` like `RevisionLabels.menuLimit` if the platform difference is intended. [refactor-leftover]

19. **Apps/Mac/PagePopovers.swift:291, 392-396** — The icon picker's save rule (`defaultSymbol`, and storing nil when the pick equals the default) is copied in `Apps/iOS/Sheets.swift:661, 722-726`. The icon-color-name to color conversion is spelled three ways: `AppServices.swift:191,195` (`.tint`), `PagePopovers.swift:423`, and `Sheets.swift:678,682,689`, next to the existing `IconColor.platformColor(_:)` (BitTextKit IconColor+Platform.swift:29). **Fix:** add a shared `PageIcon.save(pageId:symbol:color:)`, and route `.tint` and both pickers through `IconColor.platformColor(_:)`. [hidden] [surplus]

20. **Apps/Shared/SyncSettings.swift:92** — `JournalSettings.openTemplate` is a global notification with one poster and two observers that need lifecycle tricks: Mac AppDelegate.swift:115-122 (registered after launch) and iOS LibraryViewController.swift:135-144 (registered lazily on first Settings). **Fix:** have `SyncSettingsView(onEditTemplate:)` take a closure. [hidden]

21. **Apps/Mac/TasksViewController.swift:222; Apps/iOS/TasksViewController.swift:73** — Empty task text shows a literal "Untitled" instead of `PageText.untitled` (BitKit PageText.swift:9). The Mac PDF fallback name (PDFExport.swift:247) does the same. **Fix:** use `PageText.untitled`, or add `TaskItem.displayText`. [hidden]

22. **Apps/Shared/AttachmentServices.swift:76-78** — `AttachmentServices.store` only forwards to `App.store.addBlob`. The "files to blob lines" loop is copied three times: Mac CompletionController.swift:112-119, iOS PageHost.swift:248-256, Mac LaunchHooks.swift:214-218. The Mac's `storeAttachment` wiring is also repeated (Mac EditorViewController.swift:71, JournalViewController.swift:373). **Fix:** replace them with one `AttachmentServices.lines(forFiles:) async -> [String]` and drop the pass-through. [surplus] [hidden]

23. **Apps/Shared/AppServices.swift:66** — "Find a page whose title contains this text", used for launch flags, is copied in `ShareService.swift:51`. **Fix:** add `App.page(matching:)` and use it for `-BitPage` and `-BitSharePage`. [hidden]

24. **Apps/Shared/Bench.swift:150** — `SamplePDFs` re-derives the print-font fold (`font == .newYork ? .serif : .sans`) that `PDFRendering.font(_:pageFont:)` (PDFRendering.swift:52) owns. **Fix:** call `PDFRendering.font(PrintChoice(template: t), pageFont: font)`. [hidden]

25. **Apps/Mac/PDFExport.swift:29, 38, 193-195** — The print sheet's choice and cache key (`PrintChoice(template:, font: hasFontChoice ? f : nil)` and `"template:font"`) are copied in `Apps/iOS/PDFExport.swift:29-30`, and the two key rules already differ. **Fix:** add `PDFRendering.choice(_ template:font:)` and one key function. [hidden]

26. **Apps/iOS/BitLook.swift:15** — `BitLook.textMargin = 20` copies the iPhone editor's side inset (BitTextKit BitTextView+iOS.swift:71). The Mac journal cell's `NSSize(width: 24, …)` (Mac JournalViewController.swift:350) copies BitTextView+Mac.swift:67. **Fix:** expose the side insets from `EditorMetrics` and read them there. [hidden]

27. **Apps/iOS/Info.plist:25-28** — The committed, xcodegen-generated iPhone Info.plist hard-codes `CFBundleShortVersionString` 1.0. That ignores `MARKETING_VERSION` "0.0.1" (project.yml:103), so the iPhone reports a different version from the Mac. The BG task id is also duplicated (project.yml:92 and iOS AppDelegate.swift:7), and the two targets repeat the same settings block (project.yml:47-63 and 99-108). **Fix:** use `GENERATE_INFOPLIST_FILE` and `INFOPLIST_KEY_*` like the Mac (or `$(MARKETING_VERSION)`), and move the shared keys into a settingGroup. [hidden] [surplus]

28. **Apps/Mac/MacBench.swift:150-201** — `scrollSweep` re-implements the shared `sweepSteps` loop. The height-change and knob-backward summary is duplicated in `Apps/iOS/IOSBench.swift:75-111`, as are `onlyHiddenBetween`/`onlyHidden` (MacBench:334, IOSBench:202). The IME spots in MacBench:604-609 equal IOSBench:215-220, and `frames(_:)` appears twice in IOSBench.swift (:254, :333). **Fix:** move the sweep summary, the hidden-run check and the IME spots into `Bench.swift`. [refactor-leftover]

29. **Apps/Shared/AppServices.swift:1** — This file is a grab-bag of nine unrelated types: App, Trash, RecentPages, PageTree, PageSearch, tint, PageSession, Export and RevisionLabels. `Apps/iOS/Sheets.swift` is the same on the iPhone (search, actions, preview, move, trash, Aa, icon, export). Other features sit in unrelated files: `PageRouter` (iOS CollectionViewController.swift:750), `UIImageView.repeatSymbol` (iOS TasksViewController.swift:170, used by the footer), and `CompletionCell`/`HighlightRowView` (Mac CompletionController.swift, used by Open Quickly and Trash). **Fix:** do pure moves into one file per feature (PageSession.swift, PageTree.swift, …), the same treatment as `Store+M5`. [needless]

30. **Apps/Shared/SyncSettings.swift:8, 79-82** — `SyncSettingsModel`/`SyncSettingsView` is the whole Settings form (Journal, Sync and Devices), so the names no longer match. The week-start default 2 is also repeated (:82 vs JournalSettings.swift:7-10). **Fix:** rename to `SettingsView`/`SettingsModel` and take the default from `JournalSettings`. [refactor-leftover] [hidden]

31. **Apps/Shared/PageSettings.swift:9-17** — Changing one Aa setting re-reads the other so it can call `Store.setSettings(font:width:)`, which rewrites both fields. **Fix:** add per-field store setters, or optional parameters that mean "unchanged". Check first that the op keeps its field names, because the payload would then carry only the changed field. [needless]

32. **Apps/Shared/SyncController.swift:228-231; Apps/iOS/PropertiesViews.swift:133; Apps/Shared/PDFRendering.swift:46-48; Apps/Shared/AppServices.swift:114** — Small pass-throughs and over-exposure:
    - `signedOutElsewhere` only calls `clear()`.
    - `PropertiesGridView.set` only forwards to `grid.set`.
    - `PDFRendering.choice(for:)` only wraps `PrintChoice(stored:)`.
    - `PageTree.rowCounts` is public but used only inside `childCount`.

    **Fix:** inline the forwarders and make `rowCounts` private. [surplus]

33. **Apps/Shared/Completion.swift:40-45, 95-98** — The "create page" row is built twice with different titles ("Create “q”"/"New Page" vs "Create page “q”"), and `strip` filters one copy back out. **Fix:** give `items(for:excluding:)` a parameter for including the create row, and build the row only in `createItem`. [surplus]

34. **Apps/Mac/JournalViewController.swift:338** — On the Mac, journal days always use the `.mac` theme and ignore each day's Aa font. The iPhone's journal days follow it (iOS JournalViewController.swift:398-405). This was not introduced by the refactor, but it is a platform difference nobody has decided. **Fix:** either apply the day's font on the Mac with the same helper as item 2, or record that the Mac stream is deliberately uniform. [behavior?]

## Special cases still needed in this area: 22

1. PageSession: a 0.5 s save debounce, and an immediate save while the Mac app is inactive (`NSApp.isActive`, background timers are throttled).
2. PageSession: the 0.25 s retry of a remote merge while the IME is composing (kept list).
3. PageSession: `lastWrite` chaining, so quit and background can await every save.
4. PageFooterModel: a 1 s debounce before rescanning unlinked mentions.
5. ShareService: a 2 s reconcile debounce after edits settle, and `flushNow` before sleeping (10-3).
6. TaskLinger: a checked task stays 1 s, and a repeating task shows only at its new date (5-3, M5-1).
7. SyncController (iOS): the background flush waits ≤ 8 s for idle; background refresh syncs ≤ 20 s; refresh is scheduled every ≥ 15 min (no APNs, M2-13).
8. SyncController: `inBackground` re-check, so returning to the foreground during the flush doesn't stop sync.
9. SyncController (Mac): a `beginActivity` hold while the outbox is non-empty, against App Nap.
10. SyncController: the `@Sendable` ASWebAuthenticationSession completion, because it runs on an XPC queue.
11. TokenStore: a scratch store keeps its token in `meta`, not the Keychain (M2-14).
12. AttachmentServices: EXIF orientations 5-8 swap width and height; each missing blob is downloaded once.
13. Completion: slash commands apply synchronously (so /date opens @), and a link applies only if the trigger range is still there.
14. Mac CompletionController: the `accepting` guard, and a next-turn reposition after the edit moves the line.
15. Mac SidebarViewController: no reload during an inline rename (`pendingReload`), and a next-turn geometry report (layout recursion trap).
16. iOS LibraryViewController: a next-turn re-apply on an invalid reorder (reentrant apply crash), and no snapshot during a drag.
17. iOS JournalCollectionView: only the day being edited may scroll the stream.
18. EditMenuCleaner: strips Writing Tools from the Edit menu (M0-8, kept).
19. FormattingBarHost: the bar is built lazily (about 230 ms of glass on first build).
20. PageTree: depth limit 64 against parent cycles.
21. Trash: 30-day retention (Q26), one constant.
22. SearchResultsViewController (iOS): a 0.12 s full-text debounce; Mac word count: a 0.25 s debounce.

The test-only sleeps inside LaunchHooks (500-1500 ms) and `-BitDelayImages` are left out of this count. They are test scaffolding behind flags and are needed only for screenshots.
