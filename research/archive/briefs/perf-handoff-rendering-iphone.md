# iPhone rendering items handed over from perf-b (2026-11-30)

The owner narrowed perf to performance. These items from perf-b's brief move to the rendering track. None was started
in code: what follows is only what reading the code showed, so the next agent doesn't start from zero. Nothing here was
checked on the Simulator.

## 1. Sideways scroll wobble (tables, embeds)

- The horizontal scrollers inside a page:
  - the table grid, `Packages/BitTextKit/Sources/BitTextKit/TableView+iOS.swift` (`scroll`);
  - the `bit-view` embed, `Apps/iOS/CollectionBlockView.swift` (`scroll`, table and gallery).
- Code blocks and image galleries in the text don't scroll sideways on the iPhone.
- Both inner scroll views set `isDirectionalLockEnabled = true`. That only locks the inner view's own axes.
- Nothing relates the inner pans to the text view's `panGestureRecognizer`:
  - `BitTextView.gestureRecognizerShouldBegin` (`BitTextView+iOS.swift`, about line 312) keeps taps and presses off
    tables and embeds;
  - it lets every pan through, by design ("scrolling still passes through").
- Where to start:
  1. Reproduce with agent-device swipes that drift vertically. Log the text view's `contentOffset.y` during a horizontal
     drag.
  2. If the outer view moves, make the text view's pan wait for a horizontal inner pan. The native routes are:
     - the inner scroll view's `panGestureRecognizer` as a failure requirement
       (`shouldBeRequiredToFailBy` / `shouldRequireFailureOf` on the text view);
     - or, on the text view's delegate side, refusing to begin while an inner pan is `.changed`.

## 2. Settings sheet and Aa panel glass

- **Settings (iPhone)** is `SettingsView` in `Apps/Shared/SettingsView.swift`:
  - it's in a `UIHostingController` in a `NavigationStack`, from `LibraryViewController.showSettings()`;
  - its detents are `.medium()` and `.large()`, with the grabber;
  - the iPhone form has **no** background override.
- `.scrollContentBackground(.hidden)` is only on the Mac's `SettingsPaneView`.
- So the washed-out glass at the medium detent is probably iOS 27's default for a partial-height sheet over a grouped
  form, not an app override.
- Candidates to try, then compare with a stock sheet (e.g. Settings ▸ a sheet) in light and dark at both detents:
  - `.presentationBackground` or `.scrollContentBackground(.visible)`;
  - the hosting controller's `view.backgroundColor = .systemGroupedBackground`.
- **Aa panel**: `Apps/iOS/PageSettingsSheet.swift` sets `view.backgroundColor = .systemBackground`, and its share card is
  `.secondarySystemBackground`.
  - It's presented by `presentFitting(..., keepsPageLive: true)` (`Apps/iOS/Sheets.swift`).
  - `presentFitting` sets `largestUndimmedDetentIdentifier`, so iOS draws the sheet as glass over a live page: design
    pass decision 7, "If the blur behind the controls reads too busy, dimming it again is one line".
  - The grouped look probably wants `.systemGroupedBackground` with `.secondarySystemGroupedBackground` cards.

## 3. Image viewer: swipe down to dismiss

- `PageHost.wire` → `textView.callbacks.openAttachment` (`Apps/iOS/PageHost.swift`, about line 69):
  - presents `QLPreviewController` with `.fullScreen`;
  - its transition view is `PreviewSource.previewController(_:transitionViewFor:)`, a snapshot stand-in added to the
    text view.
- Proposal:
  - set `ql.preferredTransition = .zoom { ctx in … }`, as the collection gallery does
    (`CollectionViewController`, about line 744);
  - in the closure, return a stand-in at `textView.attachmentRect(src)` for the item `ql.currentPreviewItem` shows,
    so it lands on the image you end on;
  - drop the `transitionViewFor` path.
- To check: whether Quick Look's own pan competes with the zoom's interactive dismiss, and that paging between images
  still works.

## 4. Font weight match (iPhone check)

- perf-a's commit is `ffbffe1` on `perf-a` ("Shared: font weight match", `BitFonts.nanumName(for:)`):
  - New York ≤500 now cascades to NanumMyeongjoBold;
  - 600+ cascades to ExtraBold.
- It isn't merged into `perf-b`, and the mixed-line screenshots on the iPhone weren't taken.

## 5. The lead's embed and image-reveal checks

- Not started. Both concern the shared engine's reserved heights:
  - an embed's height after a view switch, filter, rows or images (`embedHeights`, `engine.invalidateEmbeds()`);
  - text below a block that changes height when the caret enters or leaves it.
- They go with perf-a's Mac fix.
