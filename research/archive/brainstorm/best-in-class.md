# Best-in-Class iOS App: what applies to bit

Date: 2026-11-30. Source: Jordan Morgan, *Best-in-Class iOS App* (`best-in-class-ios-58.pdf`, local only). Read, as PLAN §20.7 lists them (PDF page numbers): Design (Navigation, Bars, Modality, Feedback, Color, Copy, Playfulness, Gestures, Device Considerations, Feeling at Home, Keep or Cut), User experience (Launch Time, Scrolling Performance, Quick Look, Search, Loading States, State Restoration, Micro Animations, Haptics, Undo and Redo, Context Menus, Reloading Data and empty views, Hardware Keyboards, Text that Works, SF Symbols, Getting Data In and Out, Your App's Website and Open Graph) and Frameworks (AirPrint, Dark Mode, Drag and Drop, Multiple Windows, Siri Shortcuts, Share and Action Extensions, Spotlight, Quick Actions, VisionKit). Skipped on purpose: accessibility, Dynamic Type (the book leans on both; none of that is listed here), onboarding, in-app purchases, App Clips, CloudKit. The book is general advice for a broad audience, so much of it is "use the stock control", which bit already does; this digest keeps only what is concrete and not yet in bit. Page numbers are the PDF page where the advice sits (a few are the chapter's range, marked "p" with a span). "Today" means what I found in `Apps/iOS`, `Apps/Mac` and `Packages/BitTextKit` on branch `m5`; "not checked" means I did not verify it in code.

Two themes clash with PLAN §0.6 ("small on purpose": no Spotlight, Shortcuts, widgets) and need your call, not a silent change: Spotlight and App Intents/Shortcuts. They are tagged **[decide]**. The Share extension is already wanted by PLAN §10 (Q54) but does not exist yet.

Tags: **[small]** an hour or less, fine in M5. **[big]** needs its own plan item.

---

## 1. Library and navigation (iPhone Library, Mac sidebar)

- **Keep the tapped row highlighted while the next screen is open, and fade it out on the swipe back** (p464 to 465): the highlight is a breadcrumb. Today: the Library is a `UICollectionViewController`, which clears the selection in `viewWillAppear` (the right moment) unless something turned `clearsSelectionOnViewWillAppear` off. Not checked for Recent cards, Today row, and the future Tasks and Journal rows. **[small]**
- **Size classes, never `userInterfaceIdiom`** (p463 to 464, p1216). The "iPad later, no special work" plan (PLAN §0) only holds if no idiom checks creep in. A grep before the iPad work costs minutes. Today: not checked. **[small]**
- **Sidebar on iPad: two levels deep, user can hide it** (p477 to 480): a `UISplitViewController` with the same tree, not a stretched phone. Today: iPhone only. **[big]** (new "M9 iPad")
- **Bars: a back button means no other leading items; at most three trailing items on iPhone; do not mix text and glyph buttons** (p471, p485). Today: Library toolbar is journal, search, compose (three glyphs). Hold the rule for the Tasks toolbar (filter, add, more). **[small]** (a rule, no change)
- **Done goes where Apple puts it** (p474): confirm on the trailing side in every new sheet (Tasks filter, calendar). **[small]**
- **Library screen for a page with children (your 12-1)**: the book's drill-down flow wants "useful titles that say where you are" (p458). The child list's large title is the parent's title, so the back button reads the parent. **[small]** (part of 12-1)
- **Drag to move pages: spring loading** (p1134 to 1135): dragging over a collapsed row or the back button opens or pops after a beat. Today: the Library has a collection view drag and drop delegate (move only, empty `NSItemProvider`, local). Verify the system's own hover-to-expand rather than build one. **[small]**
- **Mac sidebar**: the book is iOS only. "Leave things how you left them" (p464) maps to window restoration, which bit already has (`WindowRestorer`). Nothing to add.

## 2. Editor

- **Custom actions in the text edit menu** (p936 to 937): the book's own example is a markdown editor adding "# H1" when text is selected and "Add Divider" always, via `textView(_:editMenuForTextIn:suggestedActions:)`, returning `UIMenu(children: suggestedActions + ours)`. Today: the iPhone text view has an edit-menu delegate for spelling fixes only (`SpellingMenuDelegate`); formatting lives in the floating `FormattingBar`. Add for a selection: Bold, Italic, Link to Page, Heading, Task (same verbs as the Mac Format menu), and Add Divider with no selection. **[small]**
- **`attributes: .keepsMenuPresented`** on repeatable actions such as Indent and Outdent (p937). **[small]**
- **Name the undo steps** (p824, "Undo Add Pizza"): `undoManager?.setActionName("Toggle Task")`, "Insert Image", "Edit Cell". The shake alert, the iOS three-finger-swipe toaster and the Mac Edit menu then say what changes. Today: edits are undoable (task toggle; table cells per M4-1) but no `setActionName` anywhere in the code. **[small]**
- **Show what an undo changed** (p825): after an undo outside the caret (task, table cell, image removal) scroll to it and flash it. Low value for plain typing. **[small]**
- **Shake to undo and three-finger swipe work for free** in a `UITextView` that can become first responder (p815 to 816). Today: not disabled. A test pass is enough. **[small]**
- **Haptic on the task tick** (p805 to 810): impact is for physical metaphors, selection for picking a value, notification for outcomes. Today: `UIImpactFeedbackGenerator(.light)` on the task tap (BitTextView+iOS.swift:826, the Due today list, a Library move). Reasonable; reuse one generator and call `prepare()` (the book's one-line wrapper, p809 to 810). **[small]**
- **Do not put haptics on every button** (p808 to 809): keep to task check, drop of a dragged page, pickers (stock already), and a success tick when a share link is copied or a PDF is saved. **[small]**
- **Quick Look zoom** (p679 to 680): implement `previewController(_:transitionViewFor:)` so the image grows out of the in-text thumbnail like Photos and Messages. Today: `QLPreviewController` with a one-item data source (EditorViewController.swift:104), so it slides up as a plain sheet. Mac: `QLPreviewPanel` is used; add `previewPanel(_:sourceFrameOnScreenFor:)`. **[small]**
- **One Quick Look for all images of a gallery** (p679): swipe between them instead of one file per open. Today: single item. **[small]**
- **Drop images and files into the editor; drag attachments out** (p1114 to 1130): `UITextDropDelegate` accepting image and file providers and inserting attachments like the keyboard bar's photo button; text drops already work. Drag out is `UIDragInteraction` with a file `NSItemProvider`. Today: no drop interaction in the editor. **[small]** for accepting drops; **[big]** for drag out and between windows (iPad).
- **Multi-item drag ("flocking"), drop zone highlight** (p1133, p1135 to 1136): with gallery reorder. **[big]** (M7, 6-5)
- **Text content and keyboard types** (p938): `keyboardType` and capitalisation per property type. Today: already done for number and url fields (PropertiesViews.swift:232, CollectionViewController.swift:808). Nothing to add.
- **Document scan** (p1371, `VNDocumentCameraViewController`): "Scan Document" in the attach menu produces a PDF attachment. The photo-or-file button and PDF attach exist (M4-2). Adds a camera permission prompt. **[decide]**, **[small]** if yes.
- **Scan text** (p1363, `DataScannerViewController`): insert recognised text at the caret. Not core. **[big]** (after M8, optional)
- **Live Text in photos** (p1356, p1367): full-screen Quick Look already selects text in images. Nothing to build.

## 3. Collections (table, list, gallery screens)

- **Empty and no-result states** (p866 to 870, p718): `UIContentUnavailableConfiguration` with a call to action; the stock `.search()` for no matches. Today: exactly this in `CollectionViewController` ("No Pages" with New Page, "No Matches" with Clear Filters). Reuse for Tasks and the Journal. (Already done.)
- **Animate reloads with diffable snapshots; fade, never blink; skip the animation on first load and on wholesale hierarchy changes** (p860 to 865). Today: the Library uses a diffable data source; the collection table is a custom 2-D grid (M4-8) and list and gallery are stock. Check that a new row animates in the grid. Not checked. **[small]**
- **Context menus everywhere an item appears** (p843: "do not make them available in some places and not others"). Today: collection rows have Open and Move to Trash (M4-8); the Library has the full `PageActions.menu` with a `PagePreviewController` preview. Give collection rows and tiles (and Tasks, Journal, search result rows) the same menu and preview. **[small]**
- **One submenu level, at most three inline sections, no title** (p846 to 851): Open, then Pin and Move, then a destructive section. Audit `PageActions.menu` against it (not read in full). **[small]**
- **Delay navigation until the menu closes** (p842, about a third of a second): only when no preview is used. Today: the Library commits through the preview animator, which is the right path. (No action.)
- **Filter UI: four or five options in a pull-down menu, more in a sheet** (p719 to 720). M6 adds All/Any, relative dates, group by: the filter editor becomes a sheet, quick Sort and Group stay menus. **[big]** (M6)
- **Prefetching and cell reuse** (p660 to 661): `UICollectionViewDataSourcePrefetching` for gallery thumbnails and card previews (previews are already cached by `updatedAt`, M4-16). Measure at 500 rows with `-BitBench` first. **[small]**
- **Calendar view** (2-3): not in the book. Stock `UICalendarView` with decorations for rows; give it the calendar whose `firstWeekday` comes from Settings (M4-26). **[big]** (M5 or M6 as §21 says)

## 4. Sheets and menus (Aa, share, properties, Move)

- **Modality test** (p498 to 499): a sheet only when the task is focused, different from the context, and there is no room inline. Rename inline instead of a sheet (p502); bit's first line is the title, so it complies. Aa, share, properties and Move pass the test. **[small]** (a review)
- **Aa sheet: let the page stay visible and interactive** (a reading of p500 to 501, focus versus context): set `sheet.largestUndimmedDetentIdentifier = .medium` so you watch the font and width change. Today: detents `[.medium(), .large()]` with a grabber (EditorViewController.swift:112, Sheets.swift:126), no undimmed detent. Check taps on the page behind do not fight the sheet. **[small]**
- **Every modal has an obvious exit** (p501): Done or Close on every sheet; `isModalInPresentation` only with unsaved input (the slug field). Not checked sheet by sheet. **[small]**
- **Share sheet: never rebuild it** (p957, p982 to 983): `UIActivityViewController`, `square.and.arrow.up`. Today: done. Offer proper item types (Markdown file, PDF, link) through `UIActivityItemsConfiguration` or `Transferable` (section 10). **[small]**
- **Undo instead of confirm for destructive actions** (p505 to 510, p517): Trash by swipe has Undo. Today: `showUndoTrash` shows a `UIAlertController(.actionSheet)` with "Undo" and "OK" (LibraryViewController.swift:524), which needs a tap to dismiss. Stock fix: register the restore on the view controller's `undoManager` (`setActionName("Trash Page")`), so shake and the three-finger swipe undo it with the system toaster, and drop the sheet. **[small]**
- **Confirm completed actions lightly** (p508 to 515, p794 to 795): after Copy Link, turn the button label to "Copied" for a moment and tick a haptic, rather than a custom toast. Not checked what Copy Link does today. **[small]**
- **Do not hide actions only in menus** (p844 to 845): each context action should have another visible path. Pin and Trash have swipe plus menu; check Duplicate and Share link. **[small]**

## 5. Journal and Tasks

- **A satisfying tick**: `contentTransition = .symbolEffect(.replace)` on the checkbox button (circle to checkmark), or `addSymbolEffect(.bounce)` once (p944 to 967, the symbol animations). Today: the Due today list in daily notes draws a button with a colour transformer and no animation (EditorViewController.swift:632 to 645). Matches PLAN §10 "satisfying task tick". **[small]**
- **Section headers Overdue, Today, Upcoming, No date** (5-3): stock `UICollectionLayoutListConfiguration` with `headerMode = .supplementary` and `outlineDisclosure` for collapsing. Not from the book. **[small]**
- **Friendly dates** (p545 to 548): "Today", "Tomorrow", "Yesterday" for near dates, short date otherwise, time only if it matters; use `RelativeDateTimeFormatter` or `Date.FormatStyle`. Not checked how Recent cards and the Today row format. **[small]**
- **Plural-aware counts** (p550): "1 task left", not "1 tasks left"; use inflected strings (`^[\(n) task](inflect: true)`). **[small]**
- **No pull to refresh** (p726): it is for user-triggered refreshes; sync is invisible (PLAN §0.3). (No action.)
- **Recurrence (5-4)**: checking a recurring task writes the next date into the same line as one undo step named "Complete Recurring Task". **[small]** (with 5-4)
- **Journal stream (5-1) is the book's "do not put the whole book in one text view" case** (p648): one `UITextView` per day inside a collection view, created lazily and prefetched (p660); measure with `-BitBench pagescroll`. **[big]** (M5, already planned; add a benchmark)

## 6. Search and quick open

- **Stock search in the navigation item, placeholder that says what is searched, always a clear button** (p712 to 713, p719). Today: `UISearchController`, toolbar placement (`searchBarPlacementAllowsToolbarIntegration`), placeholder "Search". Change to "Search pages" (or "Search pages and tags"). **[small]**
- **Show something before typing** (p717 to 718). Today: done, the results list shows up to 15 recent pages when the query is empty (Sheets.swift:87). Add recent searches. **[small]**
- **Search tokens** (p716 to 717, `UISearchToken`): tags, property filters and "in collection" as tokens combined in the field. Fits saved searches (8-3). **[big]** (M6)
- **Scope bar** (p713 to 714): Pages / Tasks / Rows as `scopeButtonTitles`. Today it is nil on purpose (Sheets.swift:101). Worth it only when Tasks search ships. **[small]**
- **No-results state** (p718, p866): `UIContentUnavailableConfiguration.search()` in `SearchResultsViewController`. The collection screen has it; not confirmed for the Library results. **[small]**
- **Present at once, fill in later** (p711): bit's results controller is built before the animation (LibraryViewController.swift:94). Done.
- **Spotlight** (p1326 to 1334): `CSSearchableItem` per page (title, `contentDescription` from the page preview, `relatedUniqueIdentifier`), updated on rename, deleted on Trash; open it from `CSSearchableItemActionType` in the scene delegate; `CSQueryContinuationActionType` continues a Spotlight query inside bit's search (p1329). Pair with an `NSUserActivity` so the entry gets Siri suggestions and ranking (p1328). Index stays on device. Today: none; PLAN §0.6 says no. **[decide]**, then **[big]** (M8 or later)

## 7. Empty and loading states

- **Skeletons: the book argues against them unless they match one to one** (p730 to 732): a skeleton claims to show the final layout, and block counts or heights that differ mislead; widgets get away with it because the match is exact. Your §20.6 item (a static placeholder at the stored pixel size, no shimmer, one fade-in) is the allowed case because the size is known. Keep it exactly that; the fade is the book's reload advice (p860 to 862: a short opacity fade that conveys "there was nothing, now it is here"). **[small]** (already §20.6)
- **No spinner for local loads** (p864 to 865): data from SQLite is there before the first frame ("show it right away, always"). Make the Tasks and Journal first read synchronous, then observe, so there is no empty list that pops in. **[small]**
- **Long work shows determinate progress by count** (p719, p729, p732 to 733): Export All as Markdown and PDF export: a `Progress` with a progress view, label "42 of 300 pages". Not checked what exists. **[small]**
- **Sync stays invisible**: the book's Mail status line (p514) is the opposite of PLAN §0.3. Skip.
- **Empty Library and empty Tasks**: one sentence plus a button (p718, p866). The collection screen has it; the Library with zero pages and the Tasks view should too (not checked on the Library). **[small]**

## 8. Motion and haptics

- **Micro animations: under a second, each earned** (p793 to 799). Fits bit: task check, a diffable insert, a "Copied" label (p794 to 795), the stock button highlight. PLAN §10 already limits whimsy.
- **Selection fades on pop** (p797): section 1.
- **Symbol effects** (p944 to 967): `.bounce` for a one-shot tap, `.replace` for state swaps (pin to pin.slash, circle to checkmark). Today: none used. **[small]**
- **Haptic table** (p805 to 807): impact for snapping and collisions (page dropped in place), selection for choosing (a filter toggle, a view tab; the stock segmented control already does), notification for results. Today: impact on a Library move and task toggles; selection in the print picker and a sheet (PDFExport.swift:195, Sheets.swift:944); no notification feedback. The invalid-move path (the list is put back, LibraryViewController.swift:331) should play `.error`. **[small]**
- **Core Haptics and a haptics off switch**: not needed (p807 to 808, p810).
- **Do not animate big view swaps** (p864 to 865): switching Table, List and Gallery is a cross dissolve at most. Not checked. **[small]**

## 9. Keyboard (hardware keyboard on iPhone, iPad later, Mac)

- **`UIMenuBuilder` instead of `keyCommands`** (p880 to 883): shortcuts built with `buildMenu(with:)` get categories in the hold-Command panel and a menu bar on iPad; `keyCommands` land in one flat list. Today: the iPhone `BitTextView` overrides `keyCommands` (Link ⌘K, Task ⌘⇧L, Tab and Shift-Tab, completion arrows only while open) and `AppDelegate` builds no menu. The Mac has a full `NSMenu`. Quick win: add ⌘B and ⌘I on iPhone (match the Mac Format menu), ⌘N, ⌘F. Tab stays a `UIKeyCommand` with `wantsPriorityOverSystemBehavior`, which the book says to avoid unless needed (p883); bit needs it. **[small]** for those shortcuts; **[big]** for the full `buildMenu` (iPad).
- **`discoverabilityTitle`, and disable instead of removing** (p884 to 885): override `canPerformAction` so Task is dimmed where it does not apply. **[small]**
- **Return opens, arrows move focus** (p886 to 889): `collectionView(_:performPrimaryActionForItemAt:)` instead of `didSelectItemAt`. Today: no `performPrimaryAction` in the code. Matters for keyboard users now and iPad later. **[small]**
- **Conventions** (p890 to 922 table and focus effects): Tab between groups, arrows within, Return activates, Escape dismisses; stock focus halos stay. Add Escape to close sheets. **[small]**
- **⌘P print** through `UIApplicationSupportsPrintCommand` (p1038): see section 10. **[small]**
- **Mac**: the book is iOS only; two rules still hold: named undo steps and sparing shortcuts.

## 10. Data in and out (share sheet, drag and drop, Quick Look, print, Spotlight, Shortcuts, Quick Actions, Share extension)

- **Users own their data; put export where they look first** (p968 to 975). Today: Mac File menu has Markdown, All, CSV, PDF; iPhone has "Print or Export" in the editor menu. An "Export All as Markdown" in iPhone Settings is not confirmed. **[small]**
- **`Transferable` page representations** (p970 to 972): `ProxyRepresentation` for Markdown text, `FileRepresentation` for a `.md` file, `DataRepresentation(contentType: .pdf)` for print output, so the share sheet, copy and drag draw from one definition (UIKit side: `UIActivityItemsConfiguration` and `NSItemProvider`). Today: hand-built items. **[small]** for a Markdown file provider; a custom UTI for page-to-page drag is **[big]** with iPad.
- **Share offers the right defaults** (p957, p985): Link (if shared), Markdown, PDF. **[small]**
- **Quick Look**: section 2.
- **Print** (p1031 to 1040): the PDF comes from Typst, so `UIPrintInteractionController` with `printingItem = pdfData` (p1033 to 1036) and `printInfo.jobName` set to the page title. Today: iPhone relies on the share sheet's Print item after the template picker (PDFExport.swift:6); the Mac prints through `PDFExport.run(.print…)`. A direct Print item in the editor menu saves two taps, and `UIApplicationSupportsPrintCommand` gives ⌘P on iPad (p1038). **[small]**
- **Drag and drop**: section 2 and 1. Use `UIDragPreviewParameters` so a dragged page keeps the row's rounded shape (p1137 to 1138). **[small]**
- **Offer undo after a drag** (p1139): register the move on the Library's `undoManager` ("Move Page"). Today: no undo for moves visible. **[small]**
- **App Intents and App Shortcuts** (p1290 to 1306): at most 10 shortcuts (p1305), each self-contained, runnable without opening the app, quick; order matters; make intents the single entry for common logic (p1303 to 1304) so widgets, Siri and the agent API call the same store function. Candidates: New Page, Add to Today (same as M8 `append_daily`), Open Page (an `AppEntity` with a title query), Search. `isDiscoverable = false` for intents that mean nothing alone (p1306). Today: none. **[decide]**, then **[big]** (M8, same code path as the agent API tools).
- **Home Screen Quick Actions** (p1337 to 1352): static New Page, Today and Search; dynamic the last two pages opened; four total at most (p1352). Cold launch arrives in `connectionOptions.shortcutItem`, a running app in `windowScene(_:performActionFor:)` (p1345 to 1351). Icons `UIApplicationShortcutIcon(systemImageName:)`. Today: none. One file in `AppDelegate` plus a few Info.plist keys, no new target, and it fits "small on purpose" far better than Spotlight. **[small]**
- **Share extension "Save to bit"** (p1307 to 1323): activation rule limited to a web URL, text and images (`NSExtensionActivationSupportsWebURLWithMaxCount`, never `TRUEPREDICATE`, p1312); separate process with a small memory limit (p1321 to 1322); data goes through an App Group (p1320). Share extensions sit higher in the sheet than action extensions (p1309). Add a one-line hint in Settings on how to enable it (p1323). Cheapest design: the extension writes a quick-note op to the Worker (quick notes go to today's note, M4-25) without opening the database. Today: no target. **[big]** (M8 with the agent API: same HTTP write path, or a new "M5b")
- **Handoff and a per-page user activity** (the Handoff chapter just before Text that Works, p915 to 923): keep userInfo to "just enough", the page id (p923). The same `NSUserActivity` serves state restoration, Spotlight, Siri suggestions and Handoff. Today: iPhone already creates one for restoration (AppDelegate.swift:87); the Mac has none (not checked). **[small]** to add `isEligibleForHandoff` plus the Mac side, **[big]** for Nearby (D15).

## 11. Launch and scrolling performance

- **Target about 400 ms to first interactive** (p628); cold launch has six phases, and "do the bare minimum" in `didFinishLaunching` and `scene(_:willConnectTo:)` (p629 to 633). Today: the scene builds the navigation controller and Library first, then awaits `App.prepare()` in a `Task` (good: first frame before the database). Measure with Instruments "App Launch" on a device, Release, cold, a large vault. The book's checklist: no unused linked frameworks (p631), no `dlopen` or `Bundle.load` (p631), no static initialisers (p632). Check that the Typst engine (`TypstKit`, Rust) starts on first print or first math, not at launch. **[small]** (a measurement pass)
- **Prewarming skews timings** (p634): measure several cold launches, ignore the first after install.
- **`UILaunchScreen` is an empty dictionary** (Info.plist): the launch background is the system colour; check there is no white flash in dark mode before the grouped background appears. **[small]**
- **Do not block the main thread** (p638): GRDB reads on the main actor (`observeAgenda`, tree rebuilds). Already worked on: collection refresh 53 to 22 ms (M4-16), photo scroll 87 to 5.5 ms per step (commit 674520f). The book's image advice (cache, decode at the drawn size, p674) matches that work. Remaining: Journal stream and Tasks; measure with `-BitBench`.
- **ProMotion**: `CADisableMinimumFrameDurationOnPhone` is set, so custom animations run at 120 Hz (8.33 ms per frame, p651). Done.
- **Cache measured heights** (p652 to 673, the layout section): for the table grid and Recent card previews. Previews are cached (M4-16); height cache not checked. **[small]**
- **Auto Layout is fine until Instruments says otherwise** (p652 to 673). The table is already a hand-rolled layout.

## 12. Share pages (Open Graph)

- **Rich-preview tags must be in the HTML source, not made by script** (p1007): `og:title`, an icon, `og:image`. Today: `HTMLRenderer` emits `og:type`, `og:title`, `description`, `og:description`, and `og:image` only when an image is given; no favicon and no `apple-touch-icon`. The book says Messages sometimes prefers the icon to the image on a poor connection, so ship both once branding exists (§21 10-2). **[big]** (M7, already listed)
- **Cheap tags now** (p1008): `og:url` (the canonical `/s/<slug>` URL), `og:site_name` "bit", `og:locale` from `lang`, `theme-color` with light and dark variants, and for a page with an image its first image as `og:image` (the blob is already served at `share/<slug>/b/<sha>`, M4-11). Today: not present. **[small]**
- **The page matches the app's voice** (p998 to 1002): system fonts, `color-scheme: light dark`, no scripts, `noindex`. Correct and quiet. The press-kit and SEO advice does not apply to private shares.
- **Associated Domains for `/s/` links** (p1005 to 1006): `apple-app-site-association` would open your own shared links in bit. The free personal profile cannot use Associated Domains, and Access fronts everything except `/s/*`. **[decide]**, probably no.
- **Smart App Banner** (p1008): not applicable, bit is not on the App Store.

## 13. Dark mode and color

- **Semantic colours, asset-catalog colours with dark variants** (p530 to 531, p1105 to 1108). Today: no hard-coded `UIColor(` or `NSColor(` found in `Apps/`; the accent is the system accent; the share page CSS has a dark variant (HTMLRenderer.swift:494). Done.
- **Pick the text colour first, then background, row background, accent** (p523 to 527); secondary text a few shades lighter (`secondaryLabel`, `tertiaryLabel`). Recent cards use `secondarySystemGroupedBackground`, the book's grouped background with soft rows. Done.
- **Fewer colours than the web** (p522). Today: system accent, `systemOrange` (Pin), `systemIndigo` (Move), `systemRed` (overdue). Keep the Tasks view to red for overdue and the accent for done. **[small]** (a rule)
- **Elevation in dark mode** (p1112): sheets are slightly lighter than the page when you use semantic backgrounds; do not use fixed black inside sheets. Not checked in `Sheets.swift`. **[small]**
- **Materials and vibrancy** (p1109 to 1111): on iOS 27 Liquid Glass bars and sheets come with the system; no extra `UIVisualEffectView` behind custom chrome. Today: the formatting bar avoids the keyboard accessory's opaque band (EditorViewController.swift:59). Fine.
- **Test with Environment Overrides** (p1106): flip dark mode while the app runs, on a Recent card, the table grid, a task row, an image placeholder. **[small]**
- **Share page images in dark mode**: an optional `img{filter:brightness(.9)}` under `prefers-color-scheme: dark` (common practice, not from the book). **[small]**

## 14. Copy (UI text)

- **Verb or verb-noun on every action** (p545 to 546: "Delete Message", not "Delete"). Today: "New Page", "Move to Trash", "Export as PDF…", "Open in New Window" are right. Replace the bare "OK" cancel on the Trash sheet (goes away with the undo change in section 4). **[small]**
- **One sentence, two at most** (p547 to 549). The collection empty state is one sentence. Keep Tasks and Journal text to one line.
- **No jargon, no raw errors** (p543 to 544): wrap failed export, sync and attach errors in plain advice ("Couldn't export. Try again."); not checked where `localizedDescription` reaches an alert. **[small]**
- **Formatters and plurals** (p550, p733): `ByteCountFormatter`, `RelativeDateTimeFormatter`, inflected strings. **[small]**
- **Placeholders that say what to type** (p719): "Search pages", "Add text…" (done), property name "Name".
- **Voice** (p540, p998): quiet and plain; Title Case in menus (Apple's style), sentence case in messages. No middle dots in UI text (your rule; none seen in the strings I read).

## 15. Device, gestures, keep or cut

- **Gestures are never the only path** (p564): Library swipe actions are mirrored by the context menu. Hold this for Tasks (swipe to snooze also in a menu). **[small]** (a rule)
- **Avoid edge gestures** (p564): no horizontal edge swipe for next and previous day in the Journal; the stepping buttons stay. **[small]** (a rule)
- **Safe areas and the status bar** (p572 to 574, p484): the formatting bar uses `safeAreaLayoutGuide` (EditorViewController.swift:71); the iOS 27 scroll-edge effect handles content under the bar. Nothing to add.
- **Keep or cut** (p596 to 605): every feature serves the mission; one or two "hook" features per release. For M5, keep Spotlight, Shortcuts and widgets out until you decide.
- **Playfulness** (p550 to 562): earned and small. PLAN §10 already lists the checkbox tick, disclosure spring and today transition. Nothing new.
- **iPad** (p571 to 583): reduce modality, edit inline, easier navigation. Postponed with iPad.

---

## Apply now (small), ranked by value

1. **Home Screen Quick Actions** (New Page, Today, Search, the last two pages): one `AppDelegate` change, no new target (p1337 to 1352).
2. **Trash Undo through `UndoManager`** instead of the Undo/OK action sheet, with named undo steps in the editor ("Toggle Task", "Insert Image") (p505 to 517, p811 to 825). About an hour.
3. **Custom actions in the iPhone edit menu** (Bold, Italic, Link, Heading, Task, Add Divider) through `editMenuForTextIn`, `.keepsMenuPresented` on indent (p935 to 937).
4. **Quick Look zoom from the thumbnail and one controller for a whole gallery** (`transitionViewFor`) (p679 to 680).
5. **Context menus with previews on collection rows and tiles, Tasks, Journal and search results**, the same `PageActions.menu`, audited to one submenu and three sections (p837, p843 to 851).
6. **Task tick animation (`.symbolEffect(.replace)`) and notification haptics** for outcomes (copy link, export done, invalid move `.error`); one reused generator with `prepare()` (p805 to 810).
7. **Hardware keyboard basics on iPhone**: ⌘B, ⌘I, ⌘N, ⌘F, Escape closes sheets, `discoverabilityTitle` on every `UIKeyCommand`, `performPrimaryAction` for Return in lists (p880 to 889).
8. **State restoration beyond the editor** (p735 to 745): restore the collection screen (id and view tab), Tasks and Journal; ids only (p923); add `NSUserActivityTypes` to Info.plist. The Mac already restores windows.
9. **Copy pass**: verb labels, no bare "OK", one-sentence texts, plural-aware counts, `RelativeDateTimeFormatter` for Today and Tomorrow, readable errors (p545 to 550, p733).
10. **Share page tags**: `og:url`, `og:site_name`, `og:locale`, `theme-color`, first image as `og:image` (p1007 to 1008). Branded image and favicon stay in M7.
11. Direct Print item through `UIPrintInteractionController` with the template's PDF, plus `UIApplicationSupportsPrintCommand` (p1033 to 1038).
12. Aa sheet with `largestUndimmedDetentIdentifier = .medium` so the page stays visible and live (p498 to 502).
13. Search: placeholder "Search pages", a no-results state in the Library results, recent searches (p712, p718, p719).
14. Launch measurement with Instruments (App Launch), check Typst and GRDB are off the launch path, no dark-mode flash (p628 to 635).
15. Accept image and file drops in the editor with `UITextDropDelegate`; verify the custom table grid animates inserts; determinate progress for Export All (p860 to 865, p719).
16. Handoff user activity on the page (`isEligibleForHandoff`, page id only) on iPhone and Mac (p923).

## Plan (big), with a suggested milestone

| Item | Why | Milestone |
|---|---|---|
| Journal stream, one text view per day, lazy and prefetched (5-1) | The book's "not the whole book in one text view" (p648); needs a benchmark | M5 (planned), add a pagescroll benchmark |
| Calendar view with `UICalendarView` decorations (2-3) | Month grid by a date property | M5 or M6 |
| Search tokens (`UISearchToken`) plus saved searches (8-3) | Photos-style combined queries (p716 to 717) | M6 |
| Filter editor as a sheet, quick Sort and Group as menus | Collections 2 outgrows a menu (p719 to 720) | M6 |
| Gallery reorder, multi-item drag, drop zone highlight (6-5) | p1133 to 1137 | M7 |
| Branded Open Graph image, favicon, apple-touch-icon (10-2) | p1007 to 1008; needs branding | M7 |
| Share extension "Save to bit" (Worker write or App Group) | Your Q54; shares the agent API's write path (p1307 to 1323) | M8 (or a new M5b) |
| App Intents and App Shortcuts (New Page, Add to Today, Open Page, Search) **[decide]** | Same code path as the agent API tools; conflicts with PLAN §0.6 (p1290 to 1306) | M8 |
| Core Spotlight plus `NSUserActivity` per page **[decide]** | Conflicts with PLAN §0.6; device-only index (p1324 to 1334) | M8 or later |
| Handoff and Nearby (D15) | Mac page continues on iPhone | new "Nearby" milestone |
| iPad: split view Library, `buildMenu` shortcuts with categories, drag and drop between windows, scenes per window, spring loading | The book's whole iPad story (p477 to 480, p880 to 884, p1114 to 1139, p1204 to 1230) | new "M9 iPad" |
| Document scan and text scan in the attach menu **[decide]** | Camera permission, optional (p1363, p1371) | after M8 |
| Custom UTI and `Transferable` page type for page-to-page drag | Only with iPad drag between windows (p970 to 972) | with iPad |
| Associated Domains for `/s/` links **[decide]** | Needs a paid developer account; probably no (p1005 to 1006) | none |
