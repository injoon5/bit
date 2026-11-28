# AppKit / UIKit research for bit (Nov 2026)

Verified on this Mac: macOS 27.3, Xcode 27.3 beta 2 (27C5035i), macOS 27.3 and iOS 27.3 SDKs, Swift 6.4.4. The current SDKs are iOS/macOS 27 (WWDC26, June 2026; macOS 27 is "Golden Gate"). The 26 releases (Liquid Glass, "Tahoe") came before them. When this doc says something is "in the SDK", I checked it in the local 27.3 headers. **(unverified)** marks claims I could not confirm.

## TL;DR

1. **Target iOS 27 / macOS 27 as the minimum.** Three things that matter most for bit are 27-only:
   - TextKit 2 viewport hooks on `UITextView`/`NSTextView`.
   - Attachment view-provider reuse.
   - Edge-to-edge sidebars on the Mac.

   The app is installed from Xcode for one person, so supporting 26 costs work and buys nothing.
2. **Sidebar: the floating inset sidebar is gone in macOS 27.** A standard `NSSplitViewItem(sidebarWithViewController:)` now runs edge to edge and full height. It is still glass, though, not opaque. To get the opaque look, keep the `.sidebar` behavior and put an opaque background view inside the sidebar. Don't drop to a `.default` item: that loses collapse behavior, the toolbar tracking separator and the standard sidebar metrics.
3. **Editor: subclass `NSTextView` and `UITextView` with TextKit 2. Don't build a custom view like STTextView.** At WWDC26 Apple added exactly the hooks a live-preview editor needs: `NSTextViewportLayoutControllerDelegate` overrides, rendering surfaces and attachment reuse. An Apple TextKit engineer says subclassing the framework view is "definitely the best way to go". A custom view would lose IME, accessibility, dictation, undo and selection, which are exactly what bit's Korean requirement depends on. Known risks remain: estimated document height, scroll jitter on long documents, and caret placement in long documents. Test them in M0.
4. **No AI:** set `writingToolsBehavior = .none` on every text view. On iOS 27 also set the new `grammarCheckingType = .no` (iOS 27 adds Apple Intelligence grammar checking). On the Mac, turn off `isGrammarCheckingEnabled` and set `inlinePredictionType = .no` on both platforms.
5. **Concurrency:** turn on Swift 6 mode with `MainActor` default isolation in the app targets only. Keep BitKit `nonisolated` and use `Sendable` struct records. GRDB 7.12 is current and Swift 6-clean.
6. **Tables: render a native table *view* inside an attachment** (`NSTableView` on Mac, a read-only grid on iPhone with editing in a sheet). Keep the markdown pipe text as the source. `NSTextTable` is now public on iOS 27 too, but it can't fit "one markdown row = one line" and TextKit 2 support is unconfirmed (details in "Native vs custom").

---

## 1. What's new in UIKit and AppKit (26 → 27)

**26 SDK (2025): the foundation**
- **Glass APIs:**
  - UIKit: `UIGlassEffect`, `UIGlassContainerEffect`, `UIButton.Configuration.glass()` / `.prominentGlass()`, `UIScrollEdgeEffect` (`.automatic`/`.soft`/`.hard`) and `UIBackgroundExtensionView`.
  - AppKit: `NSGlassEffectView`, `NSBackgroundExtensionView`, `NSToolbarItem.style` and `backgroundTintColor`, `NSButton` `borderShape`/`tintProminence`, and `NSScrollEdgeEffectStyle` (26.1).
- **Toolbar search on iPhone:** `navigationItem.searchBarPlacementAllowsToolbarIntegration`, plus `searchBarPlacementBarButtonItem` to place search among `toolbarItems`. This is what bit's "bottom toolbar with search" needs.
- **Bar items:** `UIBarButtonItem.hidesSharedBackground` and `sharesBackground` control how bar buttons group into glass capsules. `UIBarButtonItem.badge` and `UINavigationItem.subtitle` are new too.
- **Observation:** UIKit automatically tracks `@Observable` reads in `layoutSubviews`, `updateProperties()` (new for `UIView`/`UIViewController`) and similar methods. It's on by default in 26. AppKit tracks reads in `layout()`, `updateConstraints()`, `draw(_:)` and `updateLayer()`. There is no AppKit `updateProperties`.
- **iPad menu bar:** `UIMainMenuSystem`.
- **AppKit split views:** `NSSplitViewItem.automaticallyAdjustsSafeAreaInsets` and top/bottom `NSSplitViewItemAccessoryViewController`s.

**27 SDK (WWDC26): smaller, but it hits text and chrome**
- **TextKit 2 hooks** (both platforms):
  - `UITextView` and `NSTextView` now conform to `NSTextViewportLayoutControllerDelegate`. Override `textViewportLayoutControllerWillLayout`, `…configureRenderingSurfaceFor…`, `…DidLayout`, `…ReceivedSetNeedsLayout` and `viewportBounds(for:)`, calling `super` in each.
  - `NSTextViewportRenderingSurface` / `NSTextViewportRenderingSurfaceKey` let you render fragments in your own views or layers.
  - `registerTextAttachmentViewProviderReusePolicy(_:forTextAttachmentViewProviderType:)` with `.onScrollingOutOfViewport` and `.onEditingInlineParagraphs` keeps attachment views alive across edits and scrolling. This fixes the flicker and lost state in inline tables and chips.
  - `NSTextLayoutManagerDelegate` gains cache and retrieve hooks for view providers.
  - `NSTextTable`/`NSTextBlock` are now public on iOS, with per-edge borders.
- **AppKit fixes:**
  - "Subclasses of `NSTextContentManager` cannot be instantiated" is fixed (FB13146578), so custom content managers are possible again.
  - New `NSTextSelectionManager`. `NSTextView` now handles selection with gesture recognizers; subclasses that override `mouseDown:` go through a compatibility path.
  - `NSRefreshController` (pull to refresh), `NSSegmentedControl.role = .tabs`, `NSToolbarItemGroup.role`, and interactive glass via `NSGlassEffectView.effectIsInteractive`.
  - Corner concentricity: `NSView.cornerConfiguration`, `.containerConcentric`.
  - Window state restoration is emphasized again (WWDC26 session 289).
- **Menus:** both platforms hide menu item symbol images by default. Use `preferredImageVisibility` to show one.
- **UIKit:**
  - Bars: `navigationItem.navigationBarMinimization`, `UIBarButtonItem.visibilityPriority`, and a scope bar inline with center-placed search.
  - Context menus: `UIContextMenuConfiguration.allowsTypeSelect`.
  - Scenes: `UIWindowScene.closureConfirmation`, scene accessories, and `UIArrangementViewController` (27.1, a new adaptive primary/secondary container).
  - **Scene lifecycle is now required.** Apps built with the 27 SDK fail to launch without it. A launch screen plist entry is also required.
- **Design** (automatic for any app that adopted Liquid Glass in 26):
  - Sidebars are edge to edge, selected items are semibold, and sidebar icons keep their color.
  - The toolbar is unified with a clearer divider and a background bar behind toolbar items.
  - Every window has the same corner radius.
  - The `.automatic` scroll edge effect is a hard edge under the title.

**What this means for bit:** use the scene lifecycle from day one (UIKit) and `NSWindowController` per window with restoration (AppKit). Use iOS 26 toolbar search integration for the iPhone home. Use `updateProperties()` + `@Observable` view models in UIKit and `layout()`/`updateLayer()` tracking in AppKit, instead of Combine or KVO glue. Design the editor around the 27 viewport hooks.

## 2. The Mac sidebar

**Findings**
- **macOS 26:** AppKit automatically gave `.sidebar` split items the floating, inset glass pane, and `.inspector` items edge-to-edge glass (WWDC25 session 310). No public API turned it off. An undocumented global default does (`defaults write -g NSSplitViewItemSidebarDefaultsToFloatingAppearance -bool NO`), and users report it working in Finder, Notes, Calendar and Reminders. That shows Apple's own apps used the standard floating sidebar. **(Xcode's exact treatment: unverified.)**
- **macOS 27:** the floating sidebar is gone system-wide. Sidebars "expand to the full edge of the window, with refraction continuing beneath them". Siracusa: "No more margins around sidebars". This is automatic and needs no API.
- **The 27.3 SDK header for `NSSplitViewItem` has no new sidebar-appearance API.** It still has these controls:
  - `behavior` (`.default`/`.sidebar`/`.contentList`/`.inspector`)
  - `allowsFullHeightLayout` (needs `.fullSizeContentView`)
  - `automaticallyAdjustsSafeAreaInsets` (lets the content run *under* the sidebar)
  - accessory view controllers
- **Glass sidebars come from the split item itself.** Apple says an `NSVisualEffectView` inside the sidebar "will block the glass from showing through". The same works in reverse: an opaque view you add covers it.

**Options for a flush, opaque, full-height sidebar**

| Option | Result | Cost |
|---|---|---|
| A. `.sidebar` item + opaque background view (e.g. `NSBox`/layer with `windowBackgroundColor` or a custom token) filling the sidebar VC, content **not** extended under it | Edge-to-edge (27 default), full height, opaque | Toolbar items over the sidebar are still glass capsules (desired). Small risk of system tinting or vibrancy mismatches in the source list; test with Reduce Transparency and dark mode. |
| B. `.default` item with your own outline view | Fully opaque, no glass | You lose the sidebar collapse/overlay behavior, the standard thickness, the toolbar tracking separator, the "Toggle Sidebar" integration and full-screen reveal. Not worth it. |
| C. Undocumented `UserDefaults.standard.register(defaults: ["NSSplitViewItemSidebarDefaultsToFloatingAppearance": false])` | macOS 26 only, private | Don't use it. It isn't needed on 27. |

**What this means for bit:** with a 27 minimum, use option A. If you prefer the system glass, just remove the background view. Keep `allowsFullHeightLayout = true` and `.fullSizeContentView`. Leave the editor item at `automaticallyAdjustsSafeAreaInsets = false` so the editor never slides under the sidebar.

## 3. TextKit 2 in 2026

**Findings**
- **Apple's position (WWDC26 session 370 and a forum reply from the TextKit engineer):** extend the framework views rather than writing a custom one. Custom views "lose everything the framework views provide": input, selection, accessibility, undo, dictation, inline predictions. The session shows:
  - Line numbers via the viewport delegate.
  - **Hiding text by skipping layout**: `NSTextContentStorageDelegate` `textContentManager(_:shouldEnumerate:options:)` returns `false` for collapsed paragraphs. This maps to bit's heading folding.
  - Attachment reuse.
- **Known problems that remain** (Krzyżanowski, "TextKit 2 – the promised land", Aug 2025):
  - Document height is *estimated* outside the viewport, so `usageBoundsForTextContainer` jumps around, the scroller jitters, and jumping to the end is unreliable. TextEdit shows the same glitches.
  - Only `NSTextContentStorage`/`NSTextParagraph` really work.
  - "Extra line fragment" bugs.
  - Regressions between OS versions.
  - Forum reports add: wrong total height on long documents (thread 795657), slower scrolling above about 3,000 lines (729491), and in long documents the caret sometimes lands thousands of words from the tap (FB15241823, one app reverted to TextKit 1).
  - No 2026 confirmation that any of this is fixed. **Assume it is not.**
- **Silent fallback to TextKit 1:**
  - Touching `layoutManager` (or glyph APIs or `NSTextAttachmentCell`) permanently switches the view to TextKit 1.
  - On the Mac, `NSTextTable` content was "the only thing that triggers fallback" as of macOS 26 (Apple engineer, thread 833107).
  - Printing no longer falls back (macOS 15+).
  - `NSTextViewWillSwitchToNSLayoutManagerNotification` / `…DidSwitch…` exist on AppKit. Assert on them in debug builds. UIKit has no such notification, so assert `textView.textLayoutManager != nil`.
- **Korean IME:** no TextKit 2-specific Korean bug found. General pitfalls:
  - The marked range isn't set yet in `shouldChangeTextIn` (thread 808915).
  - Korean composition interacts badly with length limits and formatters.
  - The rule: never mutate storage, restyle or re-parse while `hasMarkedText()` is true. Defer styling of the paragraph being composed until it commits.
- **Custom rendering:** `NSTextLayoutFragment` subclasses (via `textLayoutManager(_:textLayoutFragmentFor:in:)`) still draw backgrounds such as chips, callouts and code blocks. Rendering attributes are known to be flaky, so use real attributes and fragment drawing.
- **What other editors do:**
  - STTextView (custom TextKit 2 view, now on 2.3.x): its author calls TextKit 2 "not a silver bullet" and needed "a lot of workarounds".
  - Runestone (iOS) and CodeEditTextView dropped to Core Text or custom line layout for code.
  - Bear 2's "Panda" editor (now spun off as *Lettera*) is a from-scratch editor. **(Whether it uses TextKit 1 or 2: unverified.)**
  - iA Writer and Craft: **unverified**.
  - The editors that went custom are code editors or teams with years of text work. Bit is a prose editor whose top requirement is IME correctness.
- **iOS 27 grammar-check bug:** with TextKit 1 `UITextView`s, text disappears during grammar checking (thread 842744). TextKit 2 views were fine. That's another reason not to fall back.

**What this means for bit:**
- Build `BitTextView: NSTextView` and `BitTextView: UITextView` with `usingTextLayoutManager: true`. Use the shared `BitTextKit` for:
  - the `NSTextContentStorageDelegate`, which supplies display paragraphs with hidden-marker attributes
  - a custom `NSTextLayoutFragment` for chips, callouts and code backgrounds
  - viewport hooks for the folding gutter and outline
  - reuse policies for attachments
- **Hide markers with attributes, not by deleting characters.** Use zero-width/clear font runs or `shouldEnumerate` for whole lines. The storage stays exactly the markdown, so the cursor, undo and IME map 1:1. **(Whether zero-width font runs are robust under TextKit 2 is unverified. This is the M0 spike's main question.)**
- **M0 spike pass criteria:**
  - 20k words: scroll to end, ⌘↓, tap-to-caret accuracy, no height jitter you can see.
  - Korean 2-set and 3-set input mid-line next to hidden markers.
  - No fallback notification.
- If height estimation is unacceptable, the escape hatch is to force `ensureLayout` for the whole document on open. That's fine for notes-sized text, since 20k words is about 1–2 MB of layout.

## 4. Writing Tools / Apple Intelligence

**Findings**
- `writingToolsBehavior` exists on `NSTextView` (via `NSTextCheckingClient`, macOS 15+) and `UITextView` (`UITextInputTraits`, iOS 18+). `.none` means "Writing Tools will ignore this view". DTS confirms it's the supported switch.
- **There is no global or Info.plist switch.** `UITextView.appearance().writingToolsBehavior` crashed on 18.1 (thread 768711). Set it per view in your subclass `init`.
- **New in 27: Apple Intelligence grammar checking.** UIKit adds `UITextInputTraits.grammarCheckingType` (`.default`/`.no`/`.yes`, iOS 27). `NSWritingToolsCoordinator` gains a grammar presentation. AppKit's long-standing `isGrammarCheckingEnabled` remains.
- Also turn off inline predictions with `inlinePredictionType = .no` (iOS 17 / macOS 14).
- iOS 27 Siri can pull content from your drag interactions ("Ask Siri" in context menus). Bit doesn't install drag interactions on the editor, so nothing to do. If it does later, only prepare data in `sessionDidMove`.
- **(Unverified:** whether `.none` also removes every Writing Tools entry from the Mac Edit menu. If one remains, strip it in `validateMenuItem`/`menuNeedsUpdate`.)

**What this means for bit:** add one `configureNoAI()` in each `BitTextView` init that sets `writingToolsBehavior = .none`, `inlinePredictionType = .no`, `grammarCheckingType = .no` (iOS 27) / `isGrammarCheckingEnabled = false` (Mac), and also `smartInsertDelete` and smart quotes off. Bit wants raw markdown.

## 5. Swift 6 concurrency with AppKit/UIKit + GRDB

**Findings**
- Xcode 27 ships Swift 6.4. New projects default to `MainActor` default isolation plus "approachable concurrency" (`nonisolated(nonsending)` by default).
  - Gotcha: a plain `nonisolated async` function now runs on the *caller's* actor. Mark real background work `@concurrent`.
  - Gotcha: under `MainActor` default isolation, record types become main-actor-isolated and can't cross into GRDB's `@Sendable` closures. The same issue is reported widely for Core Data and SwiftData.
- GRDB 7 is Swift 6-clean (current: 7.12.0, Nov 2026). Records must be `Sendable`; use structs, since the `Record` class is discouraged. Enable `InferSendableFromCaptures` to silence method-reference warnings. `ValueObservation` delivers on the main actor by default, which suits UI.
- AppKit and UIKit types are `@MainActor`. iOS 27 marks many value types `~Sendable`, so expect new diagnostics.
- TextKit delegate callbacks are main-thread. Don't parse on a background actor and then mutate `NSTextStorage` off the main actor.

**What this means for bit:**
- **BitKit** (package): Swift 6 mode, *no* default isolation. Models are `Sendable` structs. Make `Store` and `SyncEngine` actors, or `final class … : Sendable` wrapping `DatabasePool`.
- **App targets:** `MainActor` default isolation.
- **Parser:** a pure function (`String → [StyleRun]`), cheap enough to run on the main actor per edited paragraph. Run full-document parses `@concurrent` and apply results on the main actor, checking a version number to discard stale results.
- **WebSocket:** `URLSessionWebSocketTask` inside an actor. Network.framework P2P later uses the new Swift `NetworkConnection` API **(not verified in this pass)**.

## 6. Minimum OS

**Recommendation: iOS 27.0 and macOS 27.0.** Reasons:
- Your devices already run 27.
- The editor relies on 27-only hooks: viewport delegate overrides, attachment reuse, grammar opt-out, and the `NSTextContentManager` subclass fix.
- The sidebar you want is the 27 default.
- 27 removed several Tahoe UI problems you would otherwise work around (inset sidebar, menu icons, progressive blur).

There's no audience to support. Re-check when 28 ships, but don't chase betas mid-milestone.

---

## Native vs custom

Rule: stock component first, and a custom component only where no stock one can do the job.

| Piece | Mac (AppKit) | iPhone (UIKit) | Custom? |
|---|---|---|---|
| Sidebar tree | `NSOutlineView`, source-list style, in a `.sidebar` split item; drag reorder via `pasteboardWriterForItem` | `UICollectionView` list (`.sidebar`/`.insetGrouped`) + `NSDiffableDataSourceSectionSnapshot` hierarchy + `.outlineDisclosure` accessory | No |
| `[[` link / `@` date / `/` slash completion | See below. `NSTextView`'s built-in `complete:` popup is plain strings only. Use a borderless child `NSPanel` holding a stock `NSTableView`, positioned with `firstRect(forCharacterRange:)` | No stock inline completion UI. `UIInputSuggestion` (18.4) is for *system* suggestions. Use the `inputAccessoryView` row: the formatting bar switches to a horizontal suggestions strip while `[[` is active, like QuickType | **Thin custom shell** around stock lists |
| Inline tables | Attachment view hosting `NSTableView` (column resize, header-click sort, cell editing and Tab between cells are built in) | Attachment view with a read-only grid (`UICollectionView` compositional or plain stack). Edit in a sheet with a `UICollectionView` list/form | Attachment glue only |
| Link tokens, date chips | **Not attachments.** Styled text: hidden `[[`/`|p:id]]` markers + link attribute; the chip background is drawn by the custom `NSTextLayoutFragment`. Clicks via `textView(_:clickedOn:at:)` | Same; taps via `UITextItem` (`textView(_:primaryActionFor:defaultAction:)` / `menuConfigurationFor`) | Fragment drawing only |
| Math, images, embeds | `NSTextAttachment` (images need no view provider); math and embeds use `NSTextAttachmentViewProvider` + reuse policy | Same | Provider subclass |
| Formatting bar | None: menus + ⌘B/⌘I/⌘K | `UIToolbar` as `inputAccessoryView` (gets iOS 26+ glass bar styling **(unverified)**) | No |
| Page "Aa" settings | `NSPopover` with stock `NSSegmentedControl`/`NSPopUpButton` | `UISheetPresentationController` (`.medium` detent) or popover with `.none` adaptivity; stock cells | No |
| Collections: table / list / gallery | `NSTableView` / `NSTableView` / `NSCollectionView` (compositional) | Horizontally scrolling `UICollectionView` compositional grid / `UICollectionView` list / grid | Table on iPhone is a layout, not a new control |
| ⌘K quick open | `NSPanel` (Spotlight-style) + `NSSearchField` + `NSTableView` | Use the toolbar search field itself (iOS 26 `searchBarPlacementAllowsToolbarIntegration`) with results in the search controller | Mac: assembly of stock parts |
| Share link popover | `NSPopover` + `NSSharingServicePicker` for the URL | Sheet/popover + `UIActivityViewController` | No |
| Daily note week nav | Toolbar `NSSegmentedControl` (‹ Today ›) + `NSDatePicker` (graphical) in a popover | `UICalendarView` (week selection, iOS 18) in a sheet; toolbar ‹ › buttons | A week *strip* would be custom; prefer stock |
| Search with scopes | `NSSearchToolbarItem`; scopes as `NSSegmentedControl` (`.role` default) in a top `NSSplitViewItemAccessoryViewController` | `UISearchController.searchBar.scopeButtonTitles` (iOS 27 puts the scope bar inline) | No |
| Settings, device list, QR pairing | Settings window: SwiftUI `Settings`/`Form` is clearly better here (allowed small SwiftUI). QR via `CIFilter.qrCodeGenerator` | `UICollectionView` insetGrouped or SwiftUI `Form` in `UIHostingController`; scan with VisionKit `DataScannerViewController` | No |

**Tables inside text, in detail**
- `NSTextTable`/`NSTextTableBlock` have always existed on macOS. As of macOS 26 they were the *one remaining* TextKit 1 fallback trigger in `NSTextView` (Apple engineer, thread 833107).
- iOS 27 makes them public in UIKit with an Apple article, "Adding tables to attributed strings", that renders them in `UITextView`. Ikyle's header diff calls this "TextKit 2 grows: tables".
- **Unverified:**
  - whether a TextKit 2 `NSTextView` on macOS 27 now lays tables out *without* falling back
  - whether cells are comfortably editable (Tab between cells, adding rows)
  - whether column dragging or sorting exists. It doesn't: there is no such UI in the API.
- **Structural mismatch:** each table cell must be its own paragraph, but a markdown row is one line with pipes. Using `NSTextTable` would force the text storage to differ from the markdown string. That breaks bit's "storage == markdown" invariant, which the merge, the cursor mapping and the IME rules all depend on.
- **Least-custom approach that works on both platforms:**
  - Keep the GFM pipe lines in the storage.
  - When the cursor is outside the table, collapse those paragraphs (`shouldEnumerate` → false) and show one attachment view at the table's first line, using the `.onEditingInlineParagraphs` + `.onScrollingOutOfViewport` reuse policies.
  - On the Mac, that view is a stock `NSTableView`. Edits write back to the pipe text as normal storage edits, so undo and sync see plain text.
  - On iPhone, it's a read-only grid; tapping opens the edit sheet (as PLAN §8 already says).
  - When the cursor enters the table on the Mac, show raw pipes (live-preview rule) or focus the `NSTableView`. Pick one in the M3 spike.
- Spike `NSTextTable` on 27 for an hour anyway. If TextKit 2 renders it on both platforms, a read-only *display* via a separate attributed rendering (e.g. in share/export) costs nothing extra.

**Inline completion:**
- Neither framework has a modern, styleable inline completion popover.
  - `NSTextView` has `complete:` / `completionsForPartialWordRange:` / `rangeForUserCompletion`, a 2000s-era plain-string list with no icons, subtitles or "Create page…" row, and no fuzzy ranking.
  - UIKit has nothing equivalent for app-provided items.
- So completion is one of the few justified custom pieces. Keep it a thin shell: an `NSPanel` holding an `NSTableView` on the Mac, an accessory-bar strip on iPhone.
- Pass keystrokes through by intercepting `doCommand(by:)`, so the text view stays first responder and IME keeps working.

---

## Plan changes

1. **§0 Principles / platform line:** change "iOS / macOS 26+" to **iOS 27 / macOS 27 minimum** (Xcode 27, Swift 6.4).
2. **§8 Editor:**
   - Name the approach: subclass `NSTextView`/`UITextView` with TextKit 2 (no custom view), using the 27 viewport-delegate overrides, a custom `NSTextLayoutFragment`, and the `NSTextContentStorageDelegate` for folding and marker hiding.
   - Add a "no TextKit 1 fallback" debug assertion.
   - Add a rule that nothing restyles while marked text is active.
3. **§8 Editor:** link tokens and date chips become **styled text, not `NSTextAttachmentViewProvider`s**. Keep view providers for tables, math, images and embeds, with 27 reuse policies.
4. **§8 Tables / D8:** inline table = attachment hosting stock `NSTableView` (Mac) / read-only grid + edit sheet (iPhone). The storage stays pipe-table markdown. Don't use `NSTextTable` for editing.
5. **§0.6 "no AI":** add the `configureNoAI()` checklist: `writingToolsBehavior`, `grammarCheckingType`, `inlinePredictionType`, grammar checking.
6. **§10 Design (Mac):** a "flush opaque sidebar" is the macOS 27 default plus an opaque background view. Remove any plan for a non-sidebar split item. Update D18/Q-B mockups, since the floating-sidebar mock reflects Tahoe, not 27.
7. **§10 Design (iPhone):** search = iOS 26 toolbar-integrated `UISearchController`, which doubles as quick open on iPhone. Formatting bar = `UIToolbar` `inputAccessoryView` that turns into the completion strip.
8. **§11 Repo / §12 M0:**
   - Add to M0: TextKit 2 height and jump-to-end on 20k words, tap-caret accuracy, Korean 2-set/3-set next to hidden markers, fallback assertion.
   - Add an M3 sub-spike: `NSTextTable` under TextKit 2 on 27.
9. **New concurrency note in §11:** BitKit is Swift 6 with no default isolation and `Sendable` structs. App targets use MainActor default isolation, with `@concurrent` for background parse and sync.
10. **App lifecycle:** UIKit scene delegate (mandatory with the 27 SDK) and AppKit window restoration in M1.

## Sources

**Apple**
- UIKit updates: https://developer.apple.com/documentation/updates/uikit
- macOS 27 release notes (AppKit, UIKit, Writing Tools): https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes
- WWDC26 session 370 "Elevate your app's text experience with TextKit": https://developer.apple.com/videos/play/wwdc2026/370/
- WWDC26 session 289 "Modernize your AppKit app": https://developer.apple.com/videos/play/wwdc2026/289
- WWDC26 session 278 "Modernize your UIKit app": https://developer.apple.com/videos/play/wwdc2026/278
- WWDC25 session 310 (AppKit Liquid Glass, sidebars): https://developer.apple.com/videos/play/wwdc2025/310/
- Adding tables to attributed strings: https://developer.apple.com/documentation/uikit/adding-tables-to-attributed-strings
- Forum: Text system improvements (Apple engineer recommends subclassing `UITextView`): https://developer.apple.com/forums/thread/832728
- Forum: TextKit 2 tables and printing (`NSTextTable` is the only fallback trigger): https://developer.apple.com/forums/thread/833107
- Forum: iOS 27 grammar checking hides text in TextKit 1 views: https://developer.apple.com/forums/thread/842744
- Forum: disabling Writing Tools: https://developer.apple.com/forums/thread/764462
- Forum: setting Writing Tools globally: https://developer.apple.com/forums/thread/768711
- Forum: marked text and Korean IME: https://developer.apple.com/forums/thread/808915, https://developer.apple.com/forums/thread/787069
- Forum: TextKit 2 height and long documents: https://developer.apple.com/forums/thread/795657, https://developer.apple.com/forums/thread/761364, https://developer.apple.com/forums/thread/729491
- Forum: sidebar and fullscreen on Golden Gate: https://developer.apple.com/forums/thread/842601
- Local SDK headers: Xcode 27.3 beta 2, MacOSX27.3.sdk / iPhoneOS27.3.sdk (`NSSplitViewItem.h`, `NSTextView.h`, `UITextView.h`, `UITextInputTraits.h`, `NSTextLayoutManager.h`, `NSWritingToolsCoordinator.h`, `NSTextTable.h`)

**Others**
- Michael Tsai, "Golden Gate Sidebars and Toolbars" (sidebar default key, edge-to-edge): https://mjtsai.com/blog/2026/06/09/golden-gate-sidebars-and-toolbars/
- MacRumors, Liquid Glass changes in macOS Golden Gate: https://www.macrumors.com/2026/06/09/macos-golden-gate-liquid-glass/
- 9to5Mac, Golden Gate changes: https://9to5mac.com/2026/06/09/macos-27-golden-gate-includes-these-changes-that-tahoe-critics-will-appreciate/
- Kyle Howells, "What's New in UIKit in iOS 27" (header diff): https://www.ikyle.me/blog/2026/whats-new-in-uikit-ios-27
- Marcin Krzyżanowski, "TextKit 2 – the promised land": https://blog.krzyzanowskim.com/2025/08/14/textkit-2-the-promised-land/
- STTextView: https://github.com/krzyzanowskim/STTextView (not fetched in this pass; status taken from search results and Swift Package Index)
- Apple TextKit 1 fallback triggers catalog (third party): https://sitapix.github.io/apple-text/skills/apple-text-fallback-triggers/
- GRDB Swift concurrency guide: https://github.com/groue/GRDB.swift/blob/master/GRDB/Documentation.docc/SwiftConcurrency.md; release 7.12.0: https://github.com/groue/GRDB.swift/releases
- Automatic observation tracking (Steinberger): https://steipete.me/posts/2025/automatic-observation-tracking-uikit-appkit
- Swift 6.2 default isolation gotchas: https://www.avanderlee.com/concurrency/default-actor-isolation-in-swift-6-2/
- MacRumors, iOS 27 grammar checker: https://www.macrumors.com/2026/05/18/ios-27-writing-tools-grammar-checker/
