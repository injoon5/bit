# Rendering track: results

Branch `fable-render`, from `fable-text` (the audit, [rendering-audit.md](rendering-audit.md)). This file grows as each
step lands: its proof, its numbers, and what changed in the plan.

Captures taken before 07:00 on 2026-12-01 are in-app snapshots (`-BitSnapshot`, the print path), because Screen Time
downtime shields the real window. The print path draws every view again, so it can't show a stale rendering surface;
where that matters, the proof is the logged geometry instead.

## Status

| Step | State | Commit |
|---|---|---|
| Checks (`-BitShow reveal`, `embedswitch`, `blockheights`) | Done | `5a6380e` |
| B, embed height | **Done, proven on the Mac and the iPhone** | `907e6c6` |
| A, image reveal | **Done, proven on the Mac** (the bug is Mac-only). Cause found; it is not the audit's | `e2d672e` |
| C, redraw without restyle | **Done on both** (the iPhone: `fable-2`) | `7b39598`, iPhone below |
| D, overlays in the same pass | **Done on both** for placement (the iPhone: `fable-2`). Views for blocks outside the viewport still exist | `1a313c9`, iPhone below |
| E, one owner for block geometry | **Done, proven on the Mac and the iPhone.** Heights still come from the paragraph style (the margin route is F's) | `8b68dec` |
| H, Nanum next to New York | **Done: perf-a's choice stands**, by measurement. No code change beyond its commit | `65de258` (perf-a's), `850c6b0` (the measurement) |
| G, layout stays exact after edits | **Done, proven on the Mac and the iPhone** | `1e72c0a` |
| F, the caret on an image keeps the image | **Done on both** for images, galleries and file chips (the iPhone: `fable-2`). Formulas and "images as layers" not done | `dbc9cd5`, iPhone below |

## What is left

**The iPhone half is done** (branch `fable-2`): B, E and G verified there, C, D and F made and proven there. It is
the section "The iPhone half" at the end of this file.

**Seen in a real window now** (2026-12-01, 08:28, the screen unlocked; `tools/shot.sh` on the scratch build's own
window, `fable-2`). The night's captures were all in-app snapshots (the print path), which can't show bug 2, because
Screen Time shielded the window and then the screen was locked.
- `captures/reveal-small-window.png`: after `-BitShow reveal:small` (the caret onto the image and away again, on a
  page shorter than the window), everything under the image is drawn: the gallery's line, the gallery, the text
  after it. Before A that part of the window was blank.
- `captures/embed-switch-window.png`: after `-BitShow embedswitch` (14 steps), the gallery's two rows end above
  "Between the two." and the table sits under it.
- **One thing only the real window showed, not fixed:** a red dot at the left edge under the first embed, where its
  hidden text ends (it reads as a spelling mark on zero-width text). Clearing the embed's spelling marks on every
  overlay pass, as tables do for their pipes, did not remove it (tried and taken out again), and the system's
  results are already filtered to prose. The cause isn't found; it wants a look with the design review.

**The older self-checks give the same output before and after** (the same two builds): the table self-test
(`-BitShow tabletest`: a cell edit and Tab, undo, sort, insert row, Tab past the end, ⌘↩, ⌥⌘→), line for line, and
the overlay clicks and cursors (`-BitShow hits`, `cursors`) on a page with embeds. One thing in the table
self-test looks wrong on both builds and is not from this work: after a letter is typed in the last cell of a
sorted table and Tab is pressed, the letter isn't in the table's text and no cell is being edited. It may be the
test in a background window; it wants a look in a real one.

**Left out on purpose, each said where it belongs:**
- Views only for the blocks in the viewport, with a reuse pool (E's section).
- Display formulas keeping their formula under their source (F's section).
- The marker fade still editing the storage for its eight frames (C's section).
- The journal's open, about 5 ms slower since A (each day's editor lays out twice when it first grows).
- The typography values of audit §4, callouts and highlights, the image pipeline, the selection tint over
  blocks: the Opus list, untouched here.

**Three things the audit got wrong, corrected above:** the cause of bug 2 (not the viewport: AppKit's content
view, sized a step early); "a fragment can't make room" (it can, through its margins); and "Nanum Bold will
overshoot" (it is the best match).

## B: an embed reserves the height of the view it shows

**Fix** (`BitTextView+Mac.swift`, `+iOS.swift`, `+Shared.swift`). The height a pane reports is kept for the block the
text names *at that moment* (read from the text when it measures, never a key remembered from the last pass), at
the column's width at that moment. It measures on every pass, not only for a key it has never seen. And it runs
right after a restyle (`syncEmbeds`, which sets no frames, so it is safe there) instead of a run-loop turn later, so
the frame that shows a switched view already has its height. The iPhone gets the same two changes; its views were
already recreated per view, so it only had the width problem.

**Proof.** `-BitShow embedswitch`, two embeds of the Bookshelf, the first one switching:

| Step | Before: reserved / needed | After: reserved / needed |
|---|---|---|
| start (gallery) | 420 / 420 | 420 / 420 |
| list | 288 / 288 | 288 / 288 |
| gallery | **288** / 420 | 420 / 420 |
| table | 253 / 253 | 253 / 253 |
| gallery | **253** / 420 | 420 / 420 |
| list | **420** / 288 | 288 / 288 |
| calendar | 554 / 554 | 554 / 554 |
| gallery | **288** / 420 | 420 / 420 |
| undo, redo | wrong, wrong | 420 / 420, 288 / 288 |
| window at 760 pt (gallery) | **288** / 610 | 610 / 610 |
| window back | **288** / 420 | 420 / 420 |

Before: 8 of 12 steps wrong, and the second embed's line corrupted through the shared key. After: 14 of 14 right
(two steps were added so undo and redo land on different views), and the text under each pane starts below it at
every step. Captures: `captures/embed-before-gallery.png` (the gallery's second row over "Between the two.") and
`captures/embed-after-gallery.png`, both in-app snapshots under downtime.

**Not done here.** The cache keyed by collection and view is still there; two blocks with the same collection and
view still share one entry (harmless while they measure the same). That goes with step E.

## A: what is under a block that grew shows again

**Cause.** In "Baseline" below: AppKit's clipping content view is sized before the text view is, so it keeps the old
height when the text grows.

**What was tried, in order.** The probe is worth keeping, because three reasonable fixes did nothing:

| Attempt | Result |
|---|---|
| `needsLayout = true` in `setFrameSize` when the height changes | Never ran: AppKit doesn't resize the text view through the subclass's `setFrameSize` |
| One more `layoutViewport()` after the view grew | Ran (logged), changed nothing: a viewport layout doesn't size the content view |
| Eight single actions after the bug, one per launch | `needsLayout` + `layoutSubtreeIfNeeded` fixed it at once. A frame nudge and invalidating one paragraph fixed it a turn later. Marking for display, displaying, `resizeSubviews`, laying out the content view or the superview did nothing |

**Fix** (`BitTextView+Mac.swift`, 12 lines). `layout()` notes the height, calls `super`, and if the view grew in
that pass calls `super.layout()` once more: the second pass sizes the content view to the final height. Growth
from a viewport layout outside a pass (the idle layout finishing, a jump) sets `needsLayout`. No private names in
the fix; the check reads AppKit's private view classes by name to see the bug, the app doesn't.

**Proof.** `-BitShow reveal` and its variants, and `-BitShow blockheights`. "Clipped" is the number of fragment
views that are below the content view's bottom or have no drawing:

| Check | Before: content view / clipped | After |
|---|---|---|
| Stock page, click the image, click away | 576 under 966 / **5** | 966 / 0 |
| The same, caret by the keyboard path | 576 / **5** | 966 / 0 |
| Image at 360 pt (the page fits the window in both states) | 576 under 790 / **4** | 790 / 0 |
| 60 more lines (page taller than the window) | 2029 under 2419 / 0 | 2419 / 0 |
| A 420 pt window | 572 under 962 / 0 | 966 / 0 |
| Block heights: caret out of a 240 pt image, out of a formula, a first property | ok (an embed below moved, which caused a layout) | ok |
| Block heights: 30 lines pasted, and its redo | 814 under 1480 / **5** | 1480 / 0 |

So the bug was wider than the report: any growth of the text on a page that fits the window, where nothing else
happened to cause a layout. A paste of 30 lines was blank below the old end of the page.

**Cost.** One extra layout pass in a pass where the view grows (a Return at the end of the page, a wrap onto a new
line, a day editor's first layout). Benches on the build with B and A (Release, background, downtime), against
perf-a's baseline of the same night ([baseline-mac.md](baseline-mac.md) on `perf`):

| | Baseline | With B and A |
|---|---|---|
| Typing p50, Latin / Korean / structural (`tools/bench-typing.sh 3`) | 2.6–2.7 / 2.2 / 2.8–3.0 ms | 2.6 / 2.2 / 3.0–3.1 ms |
| Long note scroll: p99, dropped, height changes | 0.9–1.2 ms, 0, 0 | 0.82 ms, 0 of 1,032, **0** |
| Image page, first scroll: p99, dropped, height changes | 0.9–1.5 ms, 0, 0–56 | 1.33 ms, 0, 58 (unchanged: step C's subject) |
| Image page, warm scroll | 1.0 ms p99, 0, 0 | 0.99 ms, 0, 1 |
| Journal, 366 days: open, scroll p99, dropped (4 runs) | 58–61 ms, 4.9–5.0, 0 | **64–67 ms**, 3.8, 0 |

Typing a plain character is unchanged. A structural edit (a new line grows the page) costs about 0.1 ms more, and
opening the journal about 5 ms more (each day's editor grows once when it first lays out). Both stay inside M9's
numbers. (Step D did not win the journal's open back, as this line first said it would: D moved the overlays, not
the day editors' first layout. It is still open.)

**Mac only.** A `UITextView` is its own scroll view and isn't sized to its text. The journal's day editors are the
same class and get the same fix.

## C: an image that arrives is drawn again, not restyled

**What was restyling.** A decode that arrived restyled its lines (attributes rewritten to the same values) to make
TextKit draw them again, and so did each of the 12 frames of its fade; a caret move restyled the lines it left and
entered whether or not anything on them showed or hid. Each restyle throws the paragraph's layout away. Off screen,
that left estimates behind: the "58 height changes" of an image page's first scroll.

**Finding a redraw that isn't a layout (Mac).** Seven ways of asking, one fragment, counting draws and layouts:

| Asked with | Fragment drew | Viewport laid out |
|---|---|---|
| `setNeedsDisplay(rect)` on the text view | no | no |
| `invalidateRenderingAttributes(for:)` | no | no |
| `addRenderingAttribute(.foregroundColor…)` | no | no |
| `invalidateLayout(for:)` | **no** | yes |
| a restyle (what bit did) | yes | yes |
| `needsDisplay` on AppKit's own view for the fragment | **yes** | **no** |
| `setNeedsDisplay` on that view's layers | yes | no |

So on macOS 27 there is no public call that draws a fragment again without laying it out, and rendering
attributes (the route Paper's write-up suggested, and bit's own notes called flaky) don't redraw at all. Even
`invalidateLayout` keeps the old drawing. The only thing that works is the fragment's own view.

**The change.**
- `EditorEngine.refresh(source:)` asks the view to draw the run again (`onRedraw`) when its size didn't change, and
  restyles only when it did (a file that landed has its real shape now) or the view can't redraw.
- Mac (`redrawFragments(in:)`): the views AppKit added are found by where they are (the one centered on the
  fragment's frame) and marked for display. If none is found (AppKit shows fragments some other way one day), it
  returns false and the engine restyles, as before. A run outside the viewport is left alone and remembered; it
  draws again when a viewport layout brings it in.
- iPhone: `redrawFragments` returns false, so it restyles as before. UIKit keeps fragments in views too, but the
  call that redraws one has to be verified in the Simulator first.
- The fade's progress is the clock's (`Attachments.fadeFraction` computes it from when the fade began). It can't
  stay below 1 when the editor that started it goes away, any editor showing the image draws its own frames, and
  the fade's timer is invalidated with its owner (it used to fire at 60 Hz forever after an editor closed mid-fade).
- A caret move restyles only if it shows or hides something: a marker, a block's source, or a line whose look
  follows the caret without a marker (a `---` rule, a footnote mark). And a flush restyles all its lines in one
  editing transaction instead of one per run of lines.

**Proof.** `-BitShow decode -BitDelayImages 1.5` ("Photos and files", images arriving 1.5 s late):

| While the four images arrived and faded in | Before (by reading: 13 restyles per image) | After |
|---|---|---|
| Restyles | about 52 | **0** |
| Viewport layouts | about 52 | **0** |
| Image fragments drawn | once per restyle | 33 (the fades' frames) |
| Still fading a second later | possible (the bug of M9) | 0 |
| 200 caret moves through plain text: restyles | 200 | **0** |
| Caret onto the title (its `#` shows): restyles | 1 | 1 |

Benches (Release, background), against the build with B and A:

| | With B and A | With C |
|---|---|---|
| Image page, first scroll: height changes, largest jump, p99 | 58, 27 pt, 1.33 ms | **0, 0, 0.79–0.86 ms** |
| Image page, warm scroll: height changes, p99 | 1, 0.99 ms | 0, 1.05–1.12 ms |
| Long note scroll: p99, dropped, height changes | 0.82 ms, 0, 0 | 0.83 ms, 0, 0 |
| Typing p50, Latin / Korean / structural | 2.6 / 2.2 / 3.0–3.1 ms | 2.5–2.6 / 2.2 / 3.1–3.2 ms |

`-BitShow decode:scroll -BitDelayImages 3` covers the case that could have gone wrong: a photo drawn as a
skeleton, scrolled away, arriving while it is off screen (where nothing is redrawn or restyled), scrolled back.
Five photos all drew their skeleton, all arrived at 3.03 s with the page back at its top; restyles +0, the page's
height 2551 before and after; stepping down the page, no photo on screen was still its skeleton.

The earlier checks still pass (`reveal`, `reveal:small`, `reveal:keys`, `embedswitch`, `blockheights`).

A note for whoever writes the next check with `-BitDelayImages`: each late image holds a thread of Swift's
concurrency pool while it waits (`Thread.sleep` in the load). With ten of them, a task's 0.9 s wait came back after
4.03 s, although the main thread never stalled (its longest gap between turns was 0.11 s, and all ten decodes ran
off it). That made this check pass vacuously three times before I looked at the clock. Checks with the flag keep to
a handful of images. Real decodes don't sleep, so this is the flag's artifact, not the app's.

**Left as it was.** The marker fade still edits the storage for its eight frames: with rendering attributes not
drawing, the only other way is to draw revealed markers in the fragment, which is more than the fade is worth
today. Formulas still restyle when they arrive, because their size changes (an estimate until the render lands).

## D: the views over the text move in the frame their lines move in

**Before.** A viewport layout asked for the overlays (tables, embeds, the properties grid) to be placed on the
next run-loop turn, because placing views inside TextKit's viewport layout re-entered it. The next turn is the next
frame. `-BitShow overlaylag` types a line above a table and an embed, runs the layout pass the display cycle would
run, and measures how far each view is from its line:

| Edit above the blocks | Before: table / embed, in the frame that shows the edit | After |
|---|---|---|
| A new line | 14 pt / 14 pt off | 0 / 0 |
| A second one | 14 / 14 | 0 / 0 |
| Both deleted | 28 / 28 | 0 / 0 |

A turn later they were on their lines in every case, before and after: a one-frame tear on every edit that moved
a line above a block.

**The change** (`BitTextView+Mac.swift`, `+Shared.swift`). `layout()` places the overlays after `super` has run:
TextKit's viewport layout is over by then, so nothing is re-entered, and it is the same pass that moved the lines.
The next-turn placement stays as the fallback for a viewport layout no pass picks up (a scroll, where nothing over
the text moves against it) and for the iPhone, where the same-pass path is the same idea in `layoutSubviews` but
hasn't been run.

**Cost.** The first version also asked for a layout pass on every viewport layout; typing p50 went up about
0.1 ms (Latin 2.7–2.8), so that request is gone: the edit's own layout pass picks the overlays up. Typing p50 with
D: 2.6 / 2.3 / 3.0–3.1 ms (four runs). Scroll (measured with the first version): long note 0.87 ms p99, 0 height
changes, 0 dropped; image page first scroll 0 height changes; 500-row collection scroll p99 6.6 ms, 1 dropped
(M9: 7–10 ms, 4). All earlier checks pass.

**Not in this step.** The audit's D also meant views only for the blocks in the viewport. `layoutOverlays` still
walks every table and embed of the page and every block still has its view. That is better done with E, where a
block's record says whether it is on screen.

## E: a block's geometry has one owner

**Before.** An image run was laid out four times with numbers that had to agree: by the engine for the reserved
height, by the fragment for drawing (from a copy of the column width kept on the layout delegate), and by the view
for clicks and for Quick Look's zoom. An embed's reserved line and its pane's frame both came from a cache keyed
by collection and view. Panes, table views and the iPhone's grids were matched to blocks by position.

**Now.**
- **Images and file chips.** The run is laid out once, when its line is styled, and the result (each rect and the
  height) is the value of the line's `.bitAttachments` attribute. The styler reserves `height`; the fragment draws
  into `rects`; clicks, the resize handle, the drop target and Quick Look read the same record
  (`EditorEngine.drawing(of:)`). The layout delegate's copy of the width is gone. A run is drawn again without a
  restyle only if a fresh layout gives the same rects.
- **Tables and embeds.** The block's first line carries a number (`.bitBlockID`). It is an attribute, so it moves
  with the text: an edit above doesn't change it, and a rewrite of the block's own text keeps it (new text takes
  the attributes of the first character it replaces). Views are paired with blocks by that number
  (`BitTextView.pair`), on both platforms; measured heights are kept by it; a number an earlier block already has
  is never used twice (text an undo puts back can carry a neighbor's attributes).
- **A view is as tall as its line** because its frame reads the line's reserved height back from the storage
  (`reservedHeight(at:)`), for embeds and tables alike. There is no second number.

**A regression found and fixed on the way.** With E, undo of a view switch left every line under the embed with
a zero frame, for good. Step D's in-pass placement ran the whole overlay pass inside `layout()`, and that pass can
measure a pane and restyle its line. A storage edit inside a layout pass asks for a layout the pass then forgets.
Now the in-pass step only moves views that exist and are paired with their block; making, measuring and updating
them happens on the next turn, outside any layout. D's lag check still reads 0.

**Proof.**
- `-BitShow blockviews`: a table and an embed typed in above an embed, a table and another embed. The three
  earlier blocks kept the very view objects they had, showing what they showed, each as tall as its line; the same
  after the new blocks were removed; and the first embed kept its pane through a view switch. (I have no run of
  this check on the code before E. That positional matching hands views to other blocks is from reading it:
  `layoutEmbeds` reused pane `n` for block `n` whenever the collection matched.)
- `embedswitch` (14 steps, undo and redo included), `reveal` (four variants), `blockheights`, `overlaylag`,
  `decode` and `decode:scroll` all pass.
- Typing p50 2.6 / 2.3 / 3.1–3.2 ms; long note scroll p99 0.9 ms, 0 height changes; image page first scroll 0 height
  changes. Both apps build.

**Not in this step.** Views still exist for every block of the page (the audit's "only in the viewport"), and
`layoutOverlays` still walks them all. Two things make that the next thing to do here rather than part of this:
it wants the iPhone verified, and a pane that is destroyed when it scrolls away loses its scroll position and any
open cell editor, so it needs a reuse pool, not just a check against the viewport.

## G: the page's height stays exact after edits

**Before.** The whole document is laid out once after open (M0-4), and the scheduler then said "complete" for
good. But TextKit lays out only what is on screen: any restyle or edit that reaches outside the viewport throws
those paragraphs' layout away, and they are estimates again. `-BitShow layoutrepair:off -BitPage long` shows it on
the 20,000-word note: a change from elsewhere that touches a line near the top and one near the end is applied as
one replacement, so the 970 lines between are restyled.

| | Without the repair | With it |
|---|---|---|
| The page's height right after the change (exact: 42,205) | 35,479 | 35,479 |
| 2.5 s later | 35,479 | **42,205** |
| Height changes while scrolling to the end | **99**, the largest 10,770 pt | **0** |

That is M0's estimated-height problem back in full, after one sync merge on a long page.

**The change** (`FullLayout.swift`, `EditorEngine.swift`, `BitTextView+Shared.swift`). After every restyle the
engine reports the range of text it covered. If that range isn't inside the viewport (whose own layout takes care
of it), the scheduler takes it up: after 0.3 s without another such report it lays the range out again in the same
6 ms idle slices as the first pass, then refreshes the viewport and the view's height. The range reaches one line
past the restyled lines: TextKit drops the layout of the paragraph after an edited one too (the first version left
exactly one 25 pt change at the end of the scroll).

It deliberately does not make jumps wait: `laidOutOffset` stays as it was, so a keystroke's "keep the caret on
screen" never triggers a whole-document layout because some line far above was restyled a moment ago.

**Cost.** Two offset lookups per restyle. Typing p50 2.6 / 2.2–2.3 / 3.0–3.2 ms; long note scroll p99 0.96 ms, 0
height changes; image page first scroll 0 height changes; journal open 56–62 ms. Every check passes.

## F: the caret on an image's line keeps the image

**Before.** Putting the caret on an image's line showed its source *instead of* the image: on the stock page the
line went from 432 pt to its source's height, the page from 966 pt to 576, and back when the caret left. That jump
is also what made bug 2 so easy to hit.

**Now (Mac).** The source shows and the run stays drawn, under its last source line
(`captures/reveal-source-kept.png`):

| The caret goes onto the image's line | Before F | With F |
|---|---|---|
| The image | gone | drawn, under its source |
| The page's height | 966 to 576 (390 pt shorter) | 966 to 1008 (42 pt taller: the source's two wrapped lines) |

**How.** This is the fragment margin the spike found. The run's last source line carries the run's record
(`.bitAttachmentsBelow`), and its fragment returns the run's height as its `bottomMargin` and draws the run in that
room. The line itself keeps its own height, so the caret is a normal caret and the text is ordinary text. Clicks,
the resize handle, the drop target and Quick Look find the run through the same record (`EditorEngine.drawn`,
`BitTextView.drawnOrigin`), wherever it is drawn. A decode or a fade step redraws it there too.

**Proof.** `-BitShow reveal` now also requires, with the caret on the line, that the image has a drawn rect and
that the page grew by less than 80 pt (a blob's source can wrap to three lines); every variant passes, and so do
`embedswitch`, `blockheights`, `overlaylag`, `blockviews`, `decode`, `decode:scroll` and `layoutrepair`. Both apps
build.

**A cost found and removed.** The first version let every fragment answer `bottomMargin`, and the next let the
layout delegate read each paragraph's attributes to pick the fragment class. Typing p50 stayed at 2.6–2.7 ms, but
the structural edits' p95 went from about 6.6 to 7.6–7.8 ms: an edit that lays the whole page out again (opening
a code fence) makes a fragment per paragraph, and reading a thousand paragraphs' attributes is about 1 ms. Now the
delegate looks at a paragraph only while the caret is in a run (`hasRunBelow`); otherwise it hands out the plain
fragment, which overrides nothing about layout. Typing p50 2.6 / 2.3 / 3.1–3.2 ms, structural p95 6.5–6.8 ms
(four of five runs; the fifth ran under load and was high across the board).

**Not done.**
- **The iPhone.** `keepsRevealedBlocks` is false there: it behaves as before. Turning it on is one line, once
  someone has put the caret on an image line in the Simulator and looked at the selection handles and the margin.
- **Display formulas** still swap to their source. The same mechanism applies; a formula's source is several lines,
  so where the formula goes (under the closing `$$`) wants a look first.
- **Images as layers.** With C, a decode and a fade no longer restyle or lay out, which was the reason for them.
  What layers would still buy is the first draw of a large image off the main thread's draw pass; that belongs
  with the image pipeline item on the Opus list.

## H: Nanum next to New York, measured over the cuts that exist

The owner's direction for this step: don't go too far, just match the existing weights well. So nothing is
synthesized (the audit's stroke idea is dropped); the only question is which of Nanum Myeongjo's three cuts goes
with each New York weight. perf-a's commit (`ffbffe1`, here `65de258`) says Bold up to weight 500, ExtraBold from 600.

`tools/weight-measure.swift` (Core Text into a bitmap, no app) sets four Korean and four English sentences in each
pairing and reports the ink per em² of the Korean lines over the Latin lines, and the stem of ㅣ over the stem of
l. The reference is Apple's own pairing, SF with Apple SD Gothic Neo: the cut whose ink ratio is nearest the
reference's reads as one weight.

| New York weight | Reference (SF + SD Gothic): ink, stem | Nanum Regular | Nanum Bold | Nanum ExtraBold |
|---|---|---|---|---|
| Regular (body), 16–17 pt | 1.06–1.07, 86–87 % | 0.75, 64–65 % | **1.02, 88 %** | 1.21, 108 % |
| Medium (links), 16–17 pt | 1.02–1.04, 76–78 % | 0.65, 53 % | 0.89, 72–73 % | 1.05, 88–90 % |
| Semibold (strong, headings), 16–22 pt | 1.06–1.07, 68–72 % | 0.59, 46 % | 0.81, 62–66 % | **0.96, 76–77 %** |
| Bold (title, H1), 26–34 pt | 1.07–1.08, 66–68 % | 0.53, 37–39 % | 0.72, 54–55 % | **0.86, 64–66 %** |

- **Body: Bold is right.** 1.02 against the reference's 1.06, where Regular is at 0.75 and ExtraBold at 1.21. The
  audit's §4.6 predicted Bold would overshoot. It doesn't; I was wrong, and perf-a's reading was right. The sheet
  (`captures/font-weights-sheet.png`, every pairing in light and dark) shows the same thing to the eye.
- **Strong and headings: ExtraBold is right,** and it is the heaviest cut there is. It is still 10 % lighter than
  the reference at semibold and 20 % lighter at bold, so a Korean title reads a little lighter than an English
  one. No existing cut closes that.
- **Medium (links, table titles) is the one close call.** By ink, ExtraBold (1.05) is nearer the reference (1.03)
  than Bold (0.89); by stem, Bold (73 %) is nearer than ExtraBold (89 %). Bold stays: with ExtraBold a Korean link
  would weigh the same as Korean bold text, and a link is already marked by its underline.

So `nanumName(for:)` stays as perf-a left it. Not seen on a device: the numbers are the same at 17 pt (the
iPhone's body size), and perf-a's window captures are on `perf` (`captures/font-{before,after}-{light,dark}.png`).

## A fragment can reserve room itself (a correction to the audit)

The audit's §5.2 said a fragment can't make room: that height has to come from the paragraph style or an
attachment. That is wrong. `NSTextLayoutFragment` has `topMargin`, `bottomMargin`, `leadingPadding` and
`trailingPadding`, and a subclass can override them. A spike gave every fragment a `bottomMargin` of 40: each
line's frame grew by 40 (the gallery's text line 25 to 65, the gallery 182 to 222) and everything below moved.

What that changes for E and F: a block's height can be the fragment's own margin, read from the block's record,
instead of a paragraph style with a forced line height on hidden text. Then

- changing a block's height is `invalidateLayout` for that one fragment, not a restyle;
- "reveal keeps the block" (F) is the source line at its normal height with the block in the margin under it,
  which also gives the caret its normal height on that line;
- the reserved height and the drawing come from one record by construction.

It needs its own proof before E leans on it (a margin that changes after layout, selection and caret rects on a
line with a margin, the iPhone), so E starts with that spike.

## Baseline: what the unfixed build does

All on scratch stores, `-BitBackground YES`, the Release build of `fable-text` plus the checks.

### Bug 1 reproduces, as the audit traced it

`-BitShow embedswitch` (two embeds of the Bookshelf; the first goes through its views):

| Step | First pane | It needs | Verdict |
|---|---|---|---|
| start (gallery) | 420 | 420 | ok |
| list | 288 | 288 | ok |
| back to gallery | **288** | 420 | wrong: the list's height |
| table | 253 | 253 | ok |
| gallery | **253** | 420 | wrong: the table's height |
| list | **420** | 288 | wrong, and the second embed's line is 420 for a table that needs 253 (both share the `table` key) |
| calendar | 554 | 554 | ok (a key not seen before) |
| gallery, then undo, redo | 288 | 420 | wrong each time |
| window narrowed to 760 pt | 288 | **610** | wrong: nothing measures again at a new width |

8 of 12 steps wrong. The capture `captures/embed-before-gallery.png` shows the gallery's second row over "Between the
two." Every reserved height is the one the previous view left under that key, which is the stale closure key of audit
§1.3; the width row is §1.3's second trigger.

### Bug 2 reproduces, and the cause is not the one the audit gave

`-BitShow reveal` puts the caret on the single image's line of "Photos and files" (a click in the image, sent
in-process) and takes it away again (a click on the first paragraph). My first run looked only at layout and passed;
the second run also looked at the views AppKit draws the fragments in, and there it is:

| State | Text view | Text uses | Viewport reaches | AppKit's content view | Fragment views with nothing drawn |
|---|---|---|---|---|---|
| open | 966 | 894 | the end, 9 paragraphs | 966 | 0 |
| source shown | 576 | 504 | the end, 9 | 966 | 0 |
| image drawn again | 966 | 894 | the end, 9 | **576** | **5: everything below the image** |
| after a 4 pt window resize | 966 | 894 | the end, 9 | **576** | **5** |

The same with the image at 360 pt (a page shorter than the window in both states: 4 empty views) and with the caret
moved by the keyboard path (5 empty). With 60 lines added under the page, nothing is empty.

**What happens.** On macOS 27 `NSTextView` doesn't draw fragments in its own `draw`: it holds a content view
(`_NSTextContentView`) with one view per fragment in the viewport. Two things run in this order:

1. in `layout()`, AppKit sizes that content view to the text view;
2. at the end of the viewport layout, AppKit makes the text view as tall as its text.

So the content view is always one step behind the text view. When the text shrinks it is too tall, which shows
nothing. When the text grows (the caret leaves an image: 576 to 966), it stays at the old height, and the fragment
views that sit below that height get nothing drawn into them. The layout is right, the frame is right, the views
are there and in place; they are empty. Nothing asks for another layout pass, so it stays that way until something
else does: a width change, a scroll that lays the viewport out again. A height-only window resize doesn't.

**Why only bit.** A text view that is its scroll view's document is never shorter than the window, so its content
view always covers what's on screen. bit's text view is exactly as tall as its text (the page footer sits under it
in a container), so on a page that fits the window the content view's height is the limit.

**Against the audit.** §1.2's R4 said the *viewport* was clipped by the frame, so the text below wasn't laid out.
That is wrong: the viewport reached the end every time, and the override of `viewportBounds(for:)` I proposed isn't
needed. What was right is the shape: the frame follows the layout, and what depends on the frame isn't told. The
three checks of §1.4 came out as predicted for a different reason (a taller page: no blank; a scroll: fixed), except
the first: a height-only window resize does not fix it.

**The fix (step A).** When the text view's height changes, ask for one more layout pass (`needsLayout = true` in
`setFrameSize`). It is the same pump `wireEngine` already runs once, after the idle layout; this makes it hold for
every height change. Proof below once the build with it has run.

The baseline also showed: after undoing a 30-line paste, `usageBoundsForTextContainer` still reported the old,
larger height (1954 against a frame of 1372). That is audit R3 seen in a log, and it is step G's subject.

## What Paper's write-ups change

The owner sent three pages by the maker of Paper, a Markdown writing app for Mac and iPhone
([part 1](https://paper.pro/dev), [part 2](https://paper.pro/internals), [part 3](https://paper.pro/apple-rich-text)).
I read all three in full.

**What they are.** Part 1 is eleven years of solo development: why native, why Objective-C, architecture, pricing.
Part 2 is how the editor works. Part 3 is a reference to `NSAttributedString` attributes. Two facts decide how far
they reach for bit:

- **Paper is on TextKit 1** ("for the time being"), with stock `NSTextView` and `UITextView`. Nothing in the three
  pages evaluates TextKit 2, names a TextKit 2 bug, or mentions an OS version. They warn about nothing on macOS or
  iOS 27 that this plan would hit, because they don't go there.
- **Paper dims Markdown syntax; it doesn't hide it,** and it has no blocks: no images in the text, no tables or
  embeds as views, no reserved heights, no custom fragment drawing. So they say nothing about block geometry (E),
  fragment margins, layers (F), same-pass overlays (D) or exact layout (G).

What does apply:

| Technique | What it is | For this plan | Cost |
|---|---|---|---|
| Decorative attributes live in the layout manager, not the storage | Paper changes colors (dimmed syntax, highlight backgrounds, light and dark) outside the editing transaction, as attributes the layout manager holds, so a color change never lays text out | **Confirms C and gives it a first mechanism.** TextKit 2 has the same thing: rendering attributes on `NSTextLayoutManager`. The marker fade (8 storage edits for one color) and the revealed marker's dimming are exactly this case. bit's own research notes call rendering attributes "flaky" on TextKit 2, so it is a test, not a given | An hour to test on both platforms; if it holds, the marker fade stops touching the storage |
| One editing transaction for everything that affects layout | Fonts and paragraph styles change inside a single begin/end pair, because each attribute change outside one costs a layout pass | **Small change to C.** `flush` opens one transaction per range of lines, and the fades open one per frame. One transaction per flush | Minutes |
| Don't restyle a paragraph on every keystroke | Paper looks at the typed character and its neighbors: if none is Markdown syntax, it restyles nothing and lets the typing attributes carry the style | **Adds to the caret-move skip (Opus item 5).** bit can do this exactly, not by guessing: its parser already says whether the line's runs and markers changed shape. If they only shifted, the typed text has the right attributes already. Typing in plain text would then restyle nothing | Intermediate. The risk is a line whose look depends on more than the parse (the slot kern on a marker's last character, spelling marks); the typing bench and the `ime` script decide |
| A setting change restyles without parsing again | Font or size changes update styling attributes only | Already how bit works (`restyleAll` keeps the parse) | None |
| Font, color and paragraph style objects are reused | Cached across keystrokes | bit caches fonts; paragraph styles are made new for every line on every restyle (`MarkdownStyler.paragraphStyle`). Worth a cache keyed by the few inputs | Easy; the typing bench says whether it pays |
| Code blocks capped in very long documents | A keystroke in a fence can restyle the whole document, so Paper stops styling them past a size | Not needed: bit's parse is incremental per line | None |
| `effectiveRange` is not the longest range | The short attribute lookup may return a shorter range than the attribute covers; use the longest-range form | **A real, small bug in bit.** Two places trust it: the hanging heading marker's width (`BitLayoutFragment.swift:322`) and the iPhone link preview's lifted range (`BitTextView+iOS.swift:921`, a link with bold inside lifts only part of itself) | Easy (added to the Opus list) |
| The text column | A preferred line length, the rest split into side insets, and a left padding as wide as `### ` so heading marks sit outside the column | Same as bit's column and hang margin. Confirms the design | None |
| A font per input language on iPhone | Paper maps the keyboard's language to a font (Korean: Apple SD Gothic Neo) | bit's SF pairing already falls back to the same face. Nothing here on matching a serif's weight, so H stands as planned: the measurement over the existing cuts | None |

**What changes in the plan.**

1. **C starts with rendering attributes** for anything that only changes color (the marker fade first), before the
   fragment-view route. The image decode and fade still need a redraw of fragment drawing, which rendering attributes
   may or may not trigger; that test stays.
2. **One transaction per flush** goes into C.
3. **The Opus list grows by two:** "no restyle while typing when the parse only shifted" (with item 5), and the two
   `effectiveRange` lookups.

**What doesn't change.** A, B, D, E, F, G and H. Paper's editor never has to keep a view and a line in step, so it
has no answer to the family this track exists for. The `topMargin` / `bottomMargin` idea for fragments that own
their height is still mine to test; nothing in these pages speaks to it.

## The iPhone half

Branch `fable-2`, 2026-12-01, on the iPhone 17 Simulator (iOS 27.3), Release, scratch stores. The Mac's checks have
iPhone counterparts now (`Apps/iOS/LaunchHooks+Render.swift`, the same `-BitShow` names, no gestures; they log to
stderr and to `tmp/bitcheck.log` in the app's container). `-BitRenderBefore YES` runs the same build with C, D and F
as they were, so every "before" below is the same binary, minutes apart.

### How UIKit shows the text (`-BitShow surfaces`)

- **The views.** The text view holds a `_UITextContainerView`, that holds a `_UITextLayoutCanvasView`, and that holds
  one `_UITextLayoutFragmentView` per fragment in the viewport. The same shape as AppKit's.
- **Who lays the viewport out.** Never the text view's own `layoutSubviews`. A scroll's viewport layout runs in the
  canvas view's `layoutSubviews`, which comes after the text view's. An edit's runs at once, inside the edit, before
  any layout pass.
- **What draws one fragment again** (the single image's fragment, counting draws and layouts):

| Asked with | Fragments drawn | Viewport laid out |
|---|---|---|
| `setNeedsDisplay` on the text view | all 3 with attachments | no |
| `invalidateRenderingAttributes(for:)` | none | no |
| `setNeedsDisplay` on the fragment's own view | that one | no |
| `setNeedsDisplay` on that view's layer | that one | no |
| `invalidateLayout(for:)` | all 3 | yes |

So the iPhone has what the Mac lacks, a public call that draws without laying out (`setNeedsDisplay` on the text
view), but it draws every fragment on screen. The fragment's own view draws just the one. Rendering attributes
don't redraw here either.

### B, E and G hold there

| Check | Result |
|---|---|
| `embedswitch` (B): two embeds, the first through gallery, list, table, calendar and back, undo, redo, then the editor at 300 pt and back | 13 of 13 steps: each view as tall as it needs, the text under it below it. At 300 pt the list needs 554 pt (452 at full width) and gets it |
| `blockviews` (E): a table and an embed typed in above an embed, a table and an embed, then removed | The three earlier blocks kept their very views, each as tall as its line, both ways. A view switch makes a new view on the iPhone (one per kind); the other two kept theirs |
| `layoutrepair` (G), the 20,000-word note, a change touching a line near the top and one near the end | With the repair: 75,359 pt, 61,935 right after, 75,359 again 2.5 s later, **0** height changes scrolling to the end. Without (`layoutrepair:off`): it stays 61,935, and the scroll has **175** height changes, the largest 17,859 pt |

Nothing needed changing for these three.

### C on the iPhone: an image that arrives is drawn again, not restyled

`redrawFragments` is one function for both platforms now (`BitTextView+Shared.swift`). Each platform only finds its
fragment views (`fragmentViews(showing:)`): on the iPhone by the class's name (`_UIText…Fragment…`) and by where
they are, as on the Mac. If none is found, the engine restyles, as before.

| `-BitShow decode -BitDelayImages 1.5` (four images arriving late and fading in) | Before | After |
|---|---|---|
| Restyles | 70 | **0** |
| Viewport layouts | 21 | **0** |
| Image fragments drawn | 63 | 37 (the fades' frames) |
| Still fading, or still a skeleton, a second later | 0 | 0 |
| 200 caret moves through plain text: restyles | 0 | 0 |
| `decode:scroll`: a photo that arrives off screen, restyles | 38 | **0**; none on screen stale when scrolled back |

### D on the iPhone: the views over the text move with their lines

The Mac's hook (place the views when the text view's layout pass ends) works for an edit on the iPhone too,
because the edit has laid the viewport out by then. It is not run on a scroll: a scroll lays the viewport out on
every step and moves nothing against the text, and the first version, which placed the views on every pass, made
each scroll step of a page with two embeds slower (p50 1.9 to 3.8 ms in the first bench round). Now the pass
places them only after something that can move a line: an edit, a restyle, a new width, the idle layout finishing.

| `-BitShow overlaylag`: a table and an embed under the edit | Before: off their lines in the frame that shows the edit | After |
|---|---|---|
| A new line above | 15 pt, 15 pt | 0, 0 |
| A second one | 15, 15 | 0, 0 |
| Both deleted | 30, 30 | 0, 0 |
| Layout passes for the three edits; in a second at rest | 5; 0 | 5; 0 |

A turn later they were on their lines in every case, before and after.

### F on the iPhone: the caret on an image's line keeps the image

One line (`keepsRevealedBlocks`). `-BitShow reveal`, the caret set on the single image's line while editing:

| | Before | After |
|---|---|---|
| The image | gone | drawn under its source, at its size |
| The page | 734 to 546 pt (188 shorter) | 734 to 803 pt (69 taller: the source's three lines) |
| The caret | on the source's last line | the same line, 8 pt above the image |
| The image at 200 pt (`reveal:small`) | | 626 to 695 pt |
| The caret away again | back to 734 | back to 734, the image where it was |

Seen in the Simulator (`captures/reveal-iphone-source-kept.png`): the source in three lines, the caret after it, the
image under it. A tap on the image there selects it: the outline and the resize handle sit on it and the menu
(Open, Add Caption) comes up, so taps, the handle and the viewer read the same record as on the Mac.

### Benches, the same build with and without C, D and F

Three rounds, the two modes alternated (`-BitRenderBefore YES` and without), launched through agent-device,
holding `bench`. Step work is the main thread's time per 24 pt scroll step; compare it with 8.33 ms.

| | Before | With C, D and F |
|---|---|---|
| Photos (48 images), scroll: p50 / p99, steps over 8.33 ms of 1,476 | 6.9–7.3 / 16.7–20.7 ms, 496–580 | 7.1–7.3 / 19.0–21.4 ms, 510–584 |
| Photos, first scroll (0.3 s after opening): p50 / p99, steps over | 6.9–7.4 / 17.3–20.1 ms, 498–594 | 7.0–7.3 / 17.5–21.0 ms, 510–587 |
| Photos, first downward sweep: height changes | 0 | 0 |
| Big embeds (two embeds of a 500-row collection), scroll: p50 / p99 (36 steps) | 6.9–7.4 / 26–46 ms | 6.6–7.4 / 28–35 ms |
| The 20,000-word note, scroll: p50 / p99, steps over of 18,660 (one run each) | 8.9 / 24.1 ms, 10,435 | 9.2 / 25.1 ms, 11,052 |
| Opening the sample page: the first editor's first frame, the second's | 122–176, 67–96 ms | 138–198, 88–101 ms |
| Opening Photos | 280–310, 100–105 ms | 249–275, 100–109 ms |
| Opening Big embeds | 228–242, 145–170 ms | 242–252, 136–155 ms |
| Journal (366 days): first layout / first frame | 103–135 / 149–203 ms | 110–126 / 166–189 ms |
| Journal, step work: p50 / p99, steps over | 0.15 / 5.7–5.8 ms, 2 | 0.15 / 5.6–5.7 ms, 0–2 |
| Journal, display-link sweep: frames dropped | 162–179 | 142–171 |

- **Scrolling and the journal are the same** within the spread of the rounds. Nothing in C, D or F runs on a scroll
  step of a page whose images have arrived.
- **The image page's first sweep has no height changes in either mode** here (the audit's baseline saw 0–12). On the
  iPhone the restyles an arrival caused are the measure: 70 to 0.
- **The long note differs by the order of the runs, not by the mode.** "Before" first: 8.9 against 9.2 ms. "After"
  first: 9.4 against 9.7 ms. Whichever runs second is about 0.3 ms slower. Its scroll step runs the same code in
  both modes (no images, no blocks).
- **Opening Big embeds: the first editor's first frame was about 12 ms later** in each of the three rounds. D gave
  the two embeds their frames in the pass before the page's first frame, so their rows were laid out before it
  instead of a turn after it. Fixed in `4b51c38`: the in-pass placement waits until a page's first overlay pass has
  run. Three more rounds on that build: first frame 221–269 ms before, 234–252 with the changes; second open 151–169
  against 138–167; the page's scroll p50 6.1–7.2 against 1.7–5.2 ms. `overlaylag` and every other check still pass.

### Found on the way, not changed

- **An editor asks for every image at two sizes as it opens**: styled once at the default column width before the
  view has its own, then again at the real width. Five photos made ten loads. The first set is wasted work on every
  open of a page with images. It belongs to the image pipeline item on the Opus list.
- **`-BitDelayImages` on the Simulator**: ten late loads held every thread of the concurrency pool, and no task's
  wait came back until they had arrived (the Mac's note, sooner). The iPhone's `decode:scroll` uses two photos.
