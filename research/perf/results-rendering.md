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
| B, embed height | **Done, proven on the Mac.** Built for iPhone, not run there (the Simulator was perf-b's all night) | `907e6c6` |
| A, image reveal | **Done, proven on the Mac** (the bug is Mac-only). Cause found; it is not the audit's | `e2d672e` |
| C, D, E, G, F, H | Not started (H's measurement script is written: existing cuts only) | |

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
numbers; the journal's open is the one to win back in step D, where the day editors stop laying out twice.

**Mac only.** A `UITextView` is its own scroll view and isn't sized to its text. The journal's day editors are the
same class and get the same fix.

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
