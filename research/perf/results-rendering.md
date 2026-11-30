# Rendering track: results

Branch `fable-render`, from `fable-text` (the audit, [rendering-audit.md](rendering-audit.md)). This file grows as each
step lands: its proof, its numbers, and what changed in the plan.

Captures taken before 07:00 on 2026-12-01 are in-app snapshots (`-BitSnapshot`, the print path), because Screen Time
downtime shields the real window. The print path draws every view again, so it can't show a stale rendering surface;
where that matters, the proof is the logged geometry instead.

## Status

| Step | State |
|---|---|
| Checks (`-BitShow reveal`, `embedswitch`, `blockheights`) | Written; first baseline runs done |
| B, embed height | Written for both platforms; reproduced on the unfixed build; proof run pending a free build slot |
| A, image reveal | **Cause not confirmed yet** (see below); a first candidate is written, not applied |
| C, D, E, G, F, H | Not started (H's measurement script is written: existing cuts only) |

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

### Bug 2 does not reproduce with a programmatic caret, and my explanation is in doubt

`-BitShow reveal` on "Photos and files" (caret onto the image's line, then an in-process click on the first
paragraph):

| State | Frame | Text uses | Viewport reaches | Fragments in it |
|---|---|---|---|---|
| open | 966 | 894 | the end | 9 |
| source shown | 576 | 504 | the end | 9 |
| image drawn again | 966 | 894 | the end | 9 |

The frame grew back, the viewport reached the last line, and all nine paragraphs had layout. So AppKit **did** lay the
viewport out again after resizing the view, at least on this path. The audit's R4 ("the viewport is clipped by the
frame and nothing lays out again") is not what happened here. I am not claiming the bug is absent: this run differs
from the owner's in three ways, and each is being closed in the next run.

1. **The click path.** A selection change that doesn't come from a real mouse event runs the "keep the caret on
   screen" pass, which calls `ensureLayout` (`BitTextView+Mac.swift`, `setSelectedRanges`). A real click skips it. The
   next run takes the click path (a check-only flag), and clicks the image itself to show the source, as the owner did.
2. **The page was 17 pt taller than the window** (966 against 949), so the view was never much shorter than what the
   scroll view shows. A variant with the image at 360 pt keeps the page shorter than the window in both states.
3. **What is drawn, not what is laid out.** On macOS 27 `NSTextView` shows each fragment in its own rendering
   surface (`_NSTextRenderingSurfacesGroupView` and `_NSTextContentView` are its subviews; it doesn't draw fragments in
   its own `draw`). "Blank below the image" can be surfaces that are missing, hidden or left at the old place while
   the layout is right. The in-app snapshot can't see that. The next run logs every surface's place after each step.

The three checks of audit §1.4 need a real window and eyes (or a real capture), which the downtime rules out tonight.
They run in the morning with `tools/shot.sh`; until then the logged surfaces stand in.

One more thing the baseline showed: after undoing a 30-line paste, `usageBoundsForTextContainer` still reported the
old, larger height (1954 against a frame of 1372). That is audit R3 (geometry going stale without notice) seen in a
log, and it is step G's subject.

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
