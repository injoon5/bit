# Hand-off to the rendering track (Mac), from perf-a, 2026-11-30

The owner moved the rendering bugs, the sideways-scroll wobble and the friction walk out of perf. This note is what
perf-a found before it stopped. Nothing here was verified in a running app: both bugs were read in code, not reproduced.
`build` and `bench` were held by perf-b at the time, and the scope change came before a build was free.

## Done and committed: font-weight match (`ffbffe1`, "Shared: font weight match")

- **What changed.** `BitFonts.nanumName(for:)`: New York at 500 or below cascades to **NanumMyeongjoBold**, and 600 or
  above to **NanumMyeongjoExtraBold** (before: Regular, Bold at 600, ExtraBold at 800+). No font file changes, and print
  (Typst) keeps its own faces.
- **Why.** Stem widths were measured on a CoreText render at 17 pt (`ㅣ` against `l`, 1/8 pt resolution):

  | Face | Stem |
  |---|---|
  | New York Regular | 1.625 pt |
  | Nanum Regular at the 0.93 cascade scale | 1.125 pt (69 %) |
  | Nanum Bold at 0.93 | 1.5 pt (92 %) |
  | Nanum ExtraBold at 0.93 | 1.875 pt, against New York Semibold's 2.375 and Bold's 2.75 |

  Apple's own SF + SD Gothic pairing sits at 83 % (1.25 against 1.5).
- **Captures.** Real window captures with `tools/shot.sh` (own PID, before the Screen Time downtime) of a mixed
  Korean/Latin page: title, body, a heading, a small heading, bold, italic, bullets, a task, a quote. They are in
  `research/perf/captures/font-{before,after}-{light,dark}.png`.
  - In both modes, Korean body text now reads at the same weight as the Latin around it.
  - In dark mode, Korean is a touch heavier than Latin, because light-on-dark glyphs bloom. It's still much closer than
    before.
- **Left for the rendering track.** Check the iPhone (perf-b had the SHA), and decide whether dark mode wants anything.

## Bug 1: an embed's reserved height after a view switch ("Winter reading", two `bit-view`s of Reading log)

**Found in code (likely root cause, not reproduced).** The problem is in
`Packages/BitTextKit/Sources/BitTextKit/BitTextView+Mac.swift`, `layoutEmbeds()` (iOS has the same shape, in
`BitTextView+iOS.swift` around line 356):

```swift
if pane.fixedViewId != (block.view ?? "table") { pane.fixedViewId = block.view ?? "table" }   // didSet → reload() → onHeightChange?()
let key = block.key                                                                            // "\(collectionId)|\(view)"
pane.onHeightChange = { … self.embedMeasured(key, height: pane.fittingHeight(width: width)) }
if embedHeights[key] == nil { pane.onHeightChange?() }
```

1. **A cross-write.** Setting `fixedViewId` reloads the pane synchronously, and `reload()` ends with `onHeightChange?()`.
   That call runs the **previous** closure, which captured the **old** key. So the new view's height is written into the
   old view's slot of `embedHeights`.
2. **A stale entry is trusted.** The new key is measured only when `embedHeights[key] == nil`. If that view was shown
   before in this editor, or was cross-written by step 1, its stale value stays as the reserved height. Example:
   - gallery to list writes the list's height under the gallery key;
   - list back to gallery finds a gallery entry, which holds the list's height, and doesn't measure;
   - the gallery then draws over the text and the second embed.

   AppKit doesn't clip subviews by default (macOS 14 and later), so the pane draws past its frame instead of being cut.
3. **Width changes may not re-measure.** `fittingHeight(width:)` depends on the width (the gallery's cards per row).
   But measuring happens only on `reload()` or a missing key, not when `layoutEmbeds` runs at a new width.
4. **Proposed fix, small.**
   - In `layoutEmbeds`, assign `onHeightChange` (with the new key) **before** changing `fixedViewId`.
   - Measure every time it lays out: `embedMeasured(key, height: pane.fittingHeight(width:))`. `embedMeasured` already
     invalidates only when the height changes by more than 0.5 pt, so this can't loop. It costs the arithmetic in
     `fittingHeight` (at most 8 rows).
   - Alternatively, key `embedHeights` by block index and view, and drop a key's entry when its block's view changes.
5. **Still to check after the fix.**
   - Whether the first frame after a switch shows the default 120 pt before the measurement lands. `setNeedsOverlayLayout`
     is a `DispatchQueue.main.async`, so a frame can go out between the text change and the measurement. If it flickers,
     measure synchronously in `rewriteEmbed` before `replaceBlock`.
   - The pane's async snapshot (a new pane measures with `snap == nil` first, then again on `apply`).
   - A row added or removed by sync (a `reload()` from the observation; it uses the current closure, so it's likely fine
     once step 1 is fixed).
   - Images in gallery cards: they don't change a card's size, so they can't change the height.

## Bug 2: text below an image line not drawn after the caret leaves it ("Photos and files")

**Not found.** These are notes only:

- **How the height changes.** The run's first line becomes `.attachments(drawing, height:)` (min/max line height, in
  `MarkdownStyler.apply`) and its other lines become `.collapsed` (0.01 pt), through `EditorEngine.restyle(lines:)`. That
  path goes `storage.beginEditing` / `endEditing`, then `onOverlaysChanged` → `setNeedsOverlayLayout()`.
- **The Mac never invalidates TextKit 2 layout.** It relies on the attribute edit alone. The iPhone path, by contrast, calls
  `tlm.invalidateLayout(for:)` and `textViewportLayoutController.layoutViewport()` after restyling galleries
  (`BitTextView+iOS.swift` around lines 1005–1025, "a line moving in or out of it below doesn't touch" it) and for
  spelling (around line 499).
- **First thing to try.** After a restyle that changes a block's height (the caret entering or leaving an attachment run,
  math, a table or an embed), invalidate the layout from that block **to the end of the viewport** and call
  `layoutViewport()`, as the iPhone does.
- **Also check `FullLayoutScheduler`.** Once complete, it never runs again for attribute-only edits. Its
  `viewDidComplete` hook is the only place that calls `layoutViewport()` on the Mac.
- **Check helper.** `handoff-rendering-mac-checks.swift.txt` (next to this note) has two launch hooks written for this
  and never compiled. Drop them in as `Apps/Mac/LaunchHooks+Perf.swift` and chain `showPerf` after `showM9` in
  `LaunchHooks.show`.
  - `-BitShow blockheights` builds a page with every height-changing block. It moves the caret into and out of each one,
    and compares the last line's y with a fresh layout (`BITCHECK blockheights:`). With `-BitSnapshot`, it captures each
    block that fails.
  - `-BitShow embedswitch` runs two embeds through every view and two window widths, and checks the pane against the
    text under it.

## Not started

The sideways-scroll wobble (Mac trackpad) and the friction walk.
