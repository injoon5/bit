# Wave and springs for bit (design pass research), 2026-11-30

Research only. No app code was changed. Wave was cloned into /private/tmp/wave-research/Wave (outside the repo) and
compiled in scratch copies to test it against bit's settings (Swift 6, strict concurrency, iOS and macOS 27 SDKs).
Context read: PLAN.md section 0, 10, 15f and research/m5/results.md. The owner's taste, from PLAN section 10 and the M5 notes:
quiet, native, "a little whimsy" on checkboxes, disclosure and the task tick, nothing bouncy in the editor, no shimmer.

## Verdict in six lines

1. Do not add Wave. It is small and MIT, but its Mac half is unsafe for bit and its iPhone half does little that stock APIs do not.
2. Stock springs cover everything bit needs: `UIView.animate(springDuration:bounce:)` on iPhone and
   `NSAnimationContext.animate(.spring(duration:bounce:))` (macOS 15+) on the Mac. Both are already in the 27 SDKs.
3. bit has no gesture-driven animation of its own. Scrolling, sheets, swipe actions, context menus and navigation already carry
   the finger's velocity because they are stock. The one real hand-made drag is the Mac properties reorder.
4. There are 7 places where motion would improve things (a few small ones), and 14 places that must stay still.
5. Today bit has zero spring code (grepped: no spring, damping or bounce anywhere in Apps or Packages).
6. Plan at the bottom: about 3 hours of work, one shared helper for iPhone, one for the Mac, no new dependency.

## 1. What Wave is

Wave (github.com/jtrivedi/Wave, by Janum Trivedi, 2.4k stars) is a spring animation engine for UIKit and AppKit.

- A `Spring` is built from `dampingRatio` (1.0 is critically damped, no overshoot; lower values wobble) and `response` (the period of
  the undamped system in seconds, roughly how long it feels). It can also be built from `stiffness` and `mass`.
- Block API on iPhone only: `Wave.animate(withSpring: Spring(dampingRatio: 0.68, response: 0.8), gestureVelocity: v) { view.animator.center = p }`.
  You set properties on `view.animator`, not on the view. Supported: frame, bounds, center, origin, alpha, backgroundColor, cornerRadius,
  scale, translation, shadow and border values. Rotation is listed as "upcoming" and has been for two years.
- Property API on both platforms: `SpringAnimator<CGFloat | CGPoint | CGSize | CGRect | colors>` with `value`, `target`, `velocity`,
  `valueChanged`, `completion`, `start()`, `stop()`. You apply the value yourself.
- The selling point is retargeting: change `target` mid flight and the animation arcs to the new target with its velocity kept.
  Gesture velocity hand-off is one parameter (`gestureVelocity`) or the `velocity` property.
- It drives everything from one display link (CADisplayLink on iPhone, CVDisplayLink on the Mac), integrating the spring itself, frame by frame.
  Animations run on the main thread. They are not Core Animation animations, so each frame costs main thread work and a layer commit.
- Sources: about 2,500 lines in 20 files, no dependencies. Docs are DocC at jtrivedi.github.io/Wave.

## 2. How it integrates, and what I measured

| Question | Answer |
|---|---|
| Install | Swift Package Manager, `.package(url: "https://github.com/jtrivedi/Wave")`. Product `Wave`. |
| Declared platforms | iOS 13+, macOS 10.12+. Manifest is swift-tools-version 5.6, so it compiles in Swift 5 language mode inside any app. |
| License | MIT (LICENSE.md in the repo). The clone has no LICENSE at the root, the GitHub API reports MIT. Fine for a public bit repo. |
| Freshness | Last tag 0.3.3 on 2025-02-17. Last code commit in the clone: 2024-06-03 (a "model updates" merge). GitHub shows a push on 2026-03-25 but no new tag. 11 open issues, all from 2023 to 2025 (SwiftUI demos, retargeting edge cases). Effectively maintenance-only. |
| Swift 6 mode | Built as its own package in Swift 6 mode with the Xcode 27.3 toolchain: fails on both platforms. Errors: `Spring.defaultAnimated`, `defaultInteractive`, `defaultNonAnimated`, `AnimationController.shared` and four associated-object keys are non-Sendable global state. iOS also gives about 12 warnings (UIView `animator`, `center`, `UIScreen.main.maximumFramesPerSecond` touched from nonisolated code). |
| Used from a Swift 6 app | Works. I built a Swift 6 package that imports Wave and calls both `Wave.animate(withSpring:gestureVelocity:)` and `SpringAnimator<CGFloat>` from a `@MainActor` class for iOS Simulator: BUILD SUCCEEDED, one warning inside Wave. Because the dependency stays in Swift 5 mode, bit's `SWIFT_STRICT_CONCURRENCY: complete` is not broken by it. `Spring` and `SpringAnimator` are plain classes, not Sendable, so they must stay on the main actor. |
| Mac support | Only the property API. Everything under `#if os(iOS)` (the `animator` proxy, UIView and CALayer properties, the block API) is missing on the Mac. There is no NSView animator. |
| Mac threading (a real problem) | The Mac display link is `CVDisplayLinkCreateWithActiveCGDisplays` plus `CVDisplayLinkSetOutputHandler`. That handler runs on a CoreVideo thread. Wave calls `frameCallback`, then `updateAnimation`, then your `valueChanged`, on that thread, with no hop to the main actor, while `AnimationController.animations` is mutated from main (`start()`) and from that thread (the update loop). So an app's `valueChanged` would mutate NSViews off the main thread, and the shared dictionary races. Under macOS 27 and Swift 6 that is a crash or a data race waiting to happen. It would have to be patched (hop to main, or use `NSView.displayLink(target:selector:)`), which means forking. |
| Deprecated API | `CVDisplayLinkCreateWithActiveCGDisplays` is deprecated since macOS 15. `UIScreen.main` is deprecated since iOS 16. |
| ProMotion | Needs `CADisableMinimumFrameDuration` in Info.plist for 120 Hz. bit already sets the iPhone key (`CADisableMinimumFrameDurationOnPhone`, project.yml:86), so the iPhone part would be fine. |
| Binary size | Release objects for iOS: 1.09 MB before linking and dead stripping (I built it with xcodebuild, Release, generic iOS). The linked cost is a fraction of that, likely a few hundred KB, against bit's 56 MB. Not a reason to say no. |

Things that are slightly worrying in the code: `Wave.animate` has `precondition(Thread.isMainThread)` and `fatalError` paths in the
display link; completion blocks fire with `finished` false on retarget (easy to misread); a non-animated update waits for the next
run loop turn (issue 26); animation delays cannot be interrupted (issue 4).

## 3. What Wave does better than stock, and where stock already suffices

| Capability | Wave | Stock on iOS 27 | Stock on macOS 27 |
|---|---|---|---|
| Spring from damping and response | `Spring(dampingRatio:response:)` | `UIView.animate(springDuration:bounce:initialSpringVelocity:delay:options:animations:completion:)` (iOS 17, in the SDK header). SwiftUI's `bounce` is about `1 - dampingRatio`, `springDuration` is about `response`. Also `UISpringTimingParameters(duration:bounce:)` (iOS 17) and the older `usingSpringWithDamping`. | `NSAnimationContext.animate(_ animation: Animation, changes:completion:)` (macOS 15, verified in the macOS 27 SwiftUI interface) with `.spring(duration:bounce:)`. Core Animation `CASpringAnimation` for layers. |
| Interruptible and retargetable | Yes, one value per property, velocity kept | Yes for UIView and layer properties: UIKit animations are additive, so starting a new spring on the same property blends from the current presentation value and keeps velocity. `UIViewPropertyAnimator` can be paused, reversed and scrubbed. | `NSAnimationContext.animate(.spring)` retargets the same way for the layer backed properties the animator proxy drives. |
| Gesture velocity hand-off | `gestureVelocity:` | `initialSpringVelocity:` (a ratio of distance, so divide points per second by the distance to travel) or `UISpringTimingParameters(dampingRatio:initialVelocity:)` | Not on the stock spring Animation (only `.interpolatingSpring(... initialVelocity:)`). Hand-off is awkward, but bit's only mouse drag settles over 0.2 s, where it cannot be seen. |
| Animate a plain number (not a layer property) | `SpringAnimator<CGFloat>`, you apply it each frame | Not directly. You write a display link yourself (bit already does this: `MarkerFade` in EditorEngine.swift:668, a 60 Hz Timer, and the bench display links). | Same. |
| Animate things Core Animation cannot (a progress that drives drawing, a text layout) | Yes, via the property API | No | No |
| Runs off the main thread | No. Every frame costs main thread time. | Yes: Core Animation springs run in the render server, which matters on a typing surface at a 3 ms p50 budget (PLAN, M5 benchmarks). | Same. |

Honest summary: Wave is genuinely better only for animating values that Core Animation cannot animate (a drawn progress, a custom
layout value) with velocity kept across retargets. bit has two such values (the text-drawn marker fade and the image fade
inside text) and both want a plain 0.2 s ease-out fade, not a spring. For every UIView, NSView and layer property, stock springs are
as good, run off the main thread, and need no dependency. On the Mac, Wave's own AppKit support is a bare display link with an
off-main callback, which is worse than stock.

Where Wave looks better in its README (the picture in picture demo) the reason is retargeting with velocity while the finger is
down and then released. bit has no draggable floating view, so that case never occurs.

## 4. Where springs or motion would help in bit

Spring values are given as Wave style `(dampingRatio, response)` and as the stock call you would actually write
(`bounce = 1 - dampingRatio`, `springDuration = response`). "Velocity" means a gesture hands its speed to the animation.
Priorities: A = visible gap in a core flow, B = nice and cheap, C = optional.

### 4.1 Candidates

| # | Where | What happens now | Proposed | Spring | Velocity | Pri |
|---|---|---|---|---|---|---|
| 1 | iPhone Tasks box, Apps/iOS/TasksViewController.swift:102-109 (button), :164 (`check`) | Tapping swaps the box image from empty to filled with no animation, then the row sits 1.0 s and the diffable data source removes it (animated, stock). | A small press and release: the box image view scales to 0.88 on touch down and springs back to 1.0 on release, while the image swaps. One `UIView.animate(springDuration: 0.3, bounce: 0.35)` on the button's `imageView`. This is the "satisfying task tick" from PLAN section 10. | (0.65, 0.30) | No | A |
| 2 | iPhone footer agenda rows ("Due today"), Apps/iOS/EditorViewController.swift:728-751 | Same box image, same instant swap (`toggleTask` then a rebuild). | Share the helper from 1. | (0.65, 0.30) | No | B |
| 3 | iPhone subpage list chevron and rows, Apps/iOS/PageChildrenView.swift:86 (`toggle`), :174 (`chevron.transform`) | Chevron snaps from 0 to 90 degrees, rows appear and vanish at once, the text view's header height jumps through `onHeightChange`. This is bit's own disclosure, the one place PLAN says "spring on disclosure". | Wrap `rebuild()` plus the height change in one spring: chevron rotates, new rows fade and slide 6 pt, the header grows. Critically damped (no overshoot) because it moves text. | (1.0, 0.35), `bounce: 0` | No | A |
| 4 | Mac properties reorder, Packages/BitTextKit/Sources/BitTextKit/PropertiesView+Mac.swift:176-225 | The ghost follows the mouse 1:1 (right). On mouse up the ghost is removed and rows rebuild instantly (`commitOrder`, `defer` at :188). The dropped row appears in its new place with no travel. | On mouse up, settle the ghost into the target slot (frame animation, about 0.25 s), then run the existing cleanup in the completion. Optionally slide the other rows to open the gap while dragging (replace nothing: keep the insertion line). | (0.85, 0.25), `.spring(duration: 0.25, bounce: 0.15)` | Yes, but invisible at 0.25 s. Skip it. | B |
| 5 | Mac Tasks row leaving, Apps/Mac/TasksViewController.swift:96 (`table.reloadData()`) and :155 (1.2 s sleep, then rebuild) | The checked row lingers 1.2 s, then every row below jumps up (full reload). iPhone animates the same event (stock diffable). | Compute the removed row index and call `table.removeRows(at:withAnimation: [.effectFade, .slideUp])` instead of `reloadData()`. Stock AppKit, not a spring (AppKit table animations are not springs, and that is fine here). Keep the scroll restore. | none | No | A |
| 6 | iPhone calendar month change, Apps/iOS/CollectionCalendar.swift:111 and Apps/iOS/CollectionViewController.swift:730 | `configure(... animated:)` takes an `animated` flag that nothing reads (the doc comment on `selectDay` says "a crossfade for a month"). Pressing Today or a dimmed neighbor day swaps the grid instantly. Paging by swipe or chevron is a stock paging scroll view (`setContentOffset(animated:)`, :144) and is fine. | Make the flag real: `UIView.transition(with: contentView, duration: 0.2, options: .transitionCrossDissolve)` around the grid update. A fade, not a spring. | none | No | B |
| 7 | Gallery card to page, iPhone, Apps/iOS/CollectionViewController.swift:545 (`open`) and :540 | Standard push. | Stock zoom transition: `editor.preferredTransition = .zoom { _ in cardView }` (iOS 18+). It is spring driven, interruptible, and the edge swipe back shrinks into the card with the finger's velocity. Gallery only (table rows and list rows stay a plain push). | system | Yes (system) | C |

Notes on the table:
- Items 1 and 2 are the whimsy PLAN asks for, and they are real views (UIButton images), not text. The tick in the editor's text is not
  one of them (see 4.2).
- Item 3 is the only one with layout risk: the subpage list sits inside the editor's header, so its height change also moves the text
  view's inset. Animate it with `UIView.animate(springDuration:bounce:)` plus `layoutIfNeeded` and test it with the keyboard up.
- Item 4 happens inside a modal `window.nextEvent(matching:)` loop. Core Animation keeps rendering during it, and the cleanup runs after the loop
  returns, so start the settle in the `.leftMouseUp` branch and finish the cleanup in its completion. With Wave this loop would also be a problem
  (its callbacks need the main run loop in common modes).
- Item 5 is the place where "interruptible" matters most today: a second checkbox click during the 1.2 s linger rebuilds the whole table.
  A diff based remove is also interruptible.

### 4.2 Motion that exists today and should stay as it is

| Where | What | Why leave it |
|---|---|---|
| Mac hover buttons: Apps/Mac/JournalViewController.swift:420, PropertiesView+Mac.swift:152, TableView+Mac.swift:481 | Alpha fade on mouse enter and exit (0.15 to 0.25 s) | A fade is right for hover. A spring on hover would shimmer as the mouse crosses rows. |
| Mac focus mode: Apps/Mac/EditorViewController.swift:322 | Word count fades in 0.2 s | One quiet fade, user triggered. |
| iPhone formatting bar: EditorViewController.swift:173, CollectionViewController.swift:240, JournalViewController.swift:345 | 0.2 s alpha fade when the keyboard appears | It follows the keyboard. Keep a plain fade. |
| Image fade-in: CollectionViewController.swift:1326, CollectionPane+Mac.swift:1226, EditorEngine.swift:525 (MarkerFade) | One 0.2 s fade over the static card, honoring Reduce Motion | M5-15 says no shimmer. A spring on opacity makes no sense. |
| Mac Journal row height: Apps/Mac/JournalViewController.swift:202-206 | `ctx.duration = 0`, deliberately instant | Height follows typing. Animating it would lag the caret. |
| PageChildrenView row highlight: PageChildrenView.swift:167 | 0.25 s release fade, instant press | Matches UIKit cells. |

### 4.3 Where nothing should animate (owner's taste: quiet, native, keyboard first)

1. Typing and any edit in the editor: no animation on the caret, line height, list indent, or marker reveal. The text view is at a 3 ms p50 budget.
2. The checkbox drawn in the editor text (Packages/BitTextKit BitLayoutFragment.swift:339, drawn in `drawDecorations`): PLAN says "nothing bouncy in the editor".
   The tick in text is a text change (`EditCommands.toggleTask`); leave it instant.
3. Mac completion popup (Apps/Mac/CompletionController.swift:156-162 and :239-242, `orderFront` and `orderOut`): keyboard driven, high frequency. No fade.
4. Mac Quick Open (QuickOpenController.swift:181) and any command palette: opens on a key, must be instant.
5. The iPhone suggestion strip (EditorViewController.swift:666-669, `isHidden` toggles): changes while typing.
6. Keyboard shortcuts of every kind: Go to Date, back and forward, Today, toggling Tasks. Switching places must not animate.
7. Mac Journal "go to a date": the journal keeps one live text view per visible day. An animated scroll across a year would build
   hundreds of text views on the way. Jump instantly (this is also why a year opens in 56 ms).
8. Journal gap marker click (Mac JournalViewController.swift:254, iPhone JournalViewController.swift:622): the day opens in place with the caret.
   Anchor scrolling is fragile here, so no row animation.
9. Mac table column resize (TableView+Mac.swift:15, :219): direct manipulation, 1:1 with the mouse. No spring, no settle.
10. The Mac sidebar (stock NSOutlineView, SidebarViewController.swift:161-222): clicks already use the stock disclosure animation.
    The programmatic `expandItem` calls at restore time must stay instant.
11. Stock sheets, popovers, alerts, context menus, swipe actions, navigation pushes (all the `present(..., animated: true)` and `pushViewController` calls).
    They already have the system's interruptible, velocity preserving spring.
12. iPhone Library drag to reorder and its tree expansion: stock diffable data source animation.
13. Scrolling in the Journal, Tasks, tables and gallery: system scroll physics only.
14. Anything the code already skips under Reduce Motion: bit checks `UIAccessibility.isReduceMotionEnabled` and
    `accessibilityDisplayShouldReduceMotion` in 9 places. New springs should reuse that same check (no new accessibility work, just no new motion where it is skipped now).

## 5. Recommendation

Wave: no, not now, not for any of the 7 candidates. Reasons, in order of weight:

1. The Mac callback thread problem. Wave's only Mac API fires `valueChanged` from a CoreVideo thread. bit is AppKit first and Swift 6 strict.
   Using it means forking and patching, which is a custom animation engine bit would own.
2. The iPhone gain is small. All iPhone candidates are springs on UIView properties (scale, alpha, frame, transform), which
   `UIView.animate(springDuration:bounce:)` runs in the render server, interruptibly, with no main thread cost.
3. No gesture-driven custom animation exists in bit. Wave's reason to exist (velocity hand-off of a finger into a custom view)
   has nothing to attach to.
4. Maintenance risk: no release since February 2025, code unchanged since June 2024, 11 open issues, not Swift 6 clean.
5. PLAN principle 1 ("no custom components unless really needed") and "Small on purpose" both point at stock.

What would change the answer: if a later milestone adds a draggable floating element (a mini player, a pinned note card, a
sidebar that tracks a pan) or an interactive scrub (a card stack dragged to a drop target), then Wave's retargeting
is worth re-checking. By then, check whether it has a Swift 6 release and a safe Mac display link. If that happens before then, vendoring
about 250 lines (the `Spring` solver and one `@MainActor SpringAnimator<CGFloat>` on `CADisplayLink` and `NSView.displayLink`) is safer than the package.

### 5.1 Stock recipes to use

iPhone:
```swift
UIView.animate(springDuration: 0.30, bounce: 0.35) { box.transform = .identity }     // tick, (0.65, 0.30)
UIView.animate(springDuration: 0.35, bounce: 0) { chevron.transform = rotated; layoutIfNeeded() }   // disclosure
```
For a gesture release with velocity, use `initialSpringVelocity` (velocity divided by distance to travel) or
`UISpringTimingParameters(dampingRatio:initialVelocity:)` inside a `UIViewPropertyAnimator`. Not needed today.

Mac:
```swift
NSAnimationContext.animate(.spring(duration: 0.25, bounce: 0.15)) { ghost.animator().frame = slot } completion: { cleanup() }
table.removeRows(at: IndexSet(integer: row), withAnimation: [.effectFade, .slideUp])   // Tasks
```
`NSAnimationContext.animate(_:changes:completion:)` takes SwiftUI's `Animation` (macOS 15), so `.spring`, `.smooth`, `.snappy` are all there.

Default feel (keep a small table, not a design system): quiet 1.0 with 0.35 (moves layout), tick 0.65 with 0.30 (a small scale), settle 0.85 with 0.25
(a dropped item). Never go below 0.6 damping. Honor Reduce Motion by passing no animation.

### 5.2 Plan (about 3 hours, in this order)

1. iPhone `BitMotion.tick(_ view: UIView)` helper in Apps/iOS/BitLook.swift (the file already has `taskBox`). Use it in TasksViewController.swift:164 and
   in the agenda row (EditorViewController.swift:728). Check on the iPhone 17 Simulator. 30 minutes. (Candidates 1 and 2)
2. PageChildrenView disclosure spring (candidate 3). Test with the keyboard up and a long list. 45 minutes.
3. Mac Tasks: replace `reloadData()` with `removeRows` for the leaving item, keep the 1.2 s linger. Tap a second box during the linger
   to confirm it does not rebuild. 40 minutes. (Candidate 5)
4. Mac properties reorder: settle the ghost on mouse up, then the existing cleanup in the completion. Test Esc, a drop on the same slot,
   a fast flick. 40 minutes. (Candidate 4)
5. Calendar crossfade on the iPhone: use the existing `animated` flag. 15 minutes. (Candidate 6)
6. Optional: zoom transition from gallery cards. 30 minutes to try, drop it if the card snapshot looks wrong with the pinned tab bar. (Candidate 7)
7. Update PLAN section 10 once done: "springs are stock (`UIView.animate(springDuration:bounce:)`, `NSAnimationContext.animate(.spring)`); Wave not used because
   its Mac display link calls back off the main thread and it is not Swift 6 clean".

Risks: the iPhone disclosure changes the text view header height while the editor may be first responder; per-frame layout of
`PageChildrenListView.layoutSubviews` is manual frames, so animate with `layoutIfNeeded` and not constraints. The Mac settle runs inside a modal event
loop, so do not read mouse state after the mouse up. Typing benchmarks do not touch any of these views, but rerun the typing and scroll
benchmarks once after step 2 because the header sits inside the text view.

## Appendix: what I ran

- `git clone --depth 1 https://github.com/jtrivedi/Wave /private/tmp/wave-research/Wave` (read README, DocC, Package.swift, Spring.swift,
  SpringAnimator.swift, AnimationController.swift, DisplayLinkProviding.swift).
- Scratch copy with tools 6.0 and `.swiftLanguageMode(.v6)`: `swift build` (macOS) and `xcodebuild -scheme Wave -destination 'generic/platform=iOS Simulator'`
  both fail with the non-Sendable global errors listed above.
- Scratch consumer package (Swift 6) importing the untouched Wave and using it from `@MainActor`: iOS Simulator build succeeds.
- Release build for generic iOS: Wave objects total 1,088,664 bytes before linking.
- `gh api repos/jtrivedi/Wave`: MIT, 2,408 stars, 11 open issues, pushed 2026-03-25, releases 0.3.1, 0.3.2, 0.3.3 (2025-02-17).
- SDK checks: `UIView.animate(springDuration:bounce:initialSpringVelocity:...)` in UIKit.swiftinterface and UIView.h (iOS 17);
  `NSAnimationContext.animate(_:changes:completion:)` and `UIView.animate(_ animation:changes:completion:)` in the SwiftUI interfaces (macOS 15, iOS 18).
