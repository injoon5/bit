# Rendering audit: text and components (Fable 5.2, read-only)

Base: `perf` at `efe0a62`. Branch: `fable-text` (this report only). Date: 2026-11-30.

Nothing was built, run or launched. Everything here comes from reading the code, the plan and results documents, the
committed screenshots and the macOS 27.3 SDK headers. Each claim is marked:

- **[read]**: follows from the code alone; I traced it line by line.
- **[likely]**: the code and the symptom fit, but one step depends on framework behavior I could not observe. An
  experiment that settles it is given.
- **[check]**: a risk I can see in the code that nobody has reported; needs a look in the running app.

What I read in full: all of `EditorEngine`, `MarkdownStyler`, `BitLayoutFragment`, `EditorTheme`, `Attachments`,
`FullLayout`, `BitFonts`, `MathImages`, `EdgeFade`, the three `BitTextView` files and `BitTextView+Images`,
`CollectionPane+Mac`, `TableView+iOS`, the Mac `EditorViewController`, the iPhone `CollectionBlockView`, `Sheets`,
`PageSettingsSheet`, `PageSession`, and the parts of `PageHost`, `LibraryViewController`, `SettingsView`,
`LinkPreview`, `CompletionController`, `CollectionCells` and the iPhone `EditorViewController` that present, size or
draw. What I only searched (for reloads, custom drawing, fixed colors, row heights, scroll setup): the sidebar, both
Tasks screens, the diff views, Open Quickly, the Mac popovers, the iPhone Library, collection screen, calendar,
properties and revision sheets, `TableView+Mac`, `ValueCell+Mac`, `CalendarGrid+Mac`, `FilterEditor+Mac`. Section 3
has a second pass for those, with screenshots, because their findings below are thinner than the editor's.

---

## 1. Root cause of the height and invalidation family

### 1.1 How a block gets its height today

A table, an embed, an image run and a display formula all work the same way. The block's first line is styled with a
0.01 pt clear font and a paragraph style whose minimum and maximum line height are the block's height; its other lines
collapse to 0.01 pt (`MarkdownStyler.swift:110-135`). The fragment then draws into that space (images, math) or a view
is laid over it (tables, embeds, the properties grid).

The height takes this path:

```
who knows the height            where it is kept                 how it reaches TextKit
-----------------------------   ------------------------------   ---------------------------------
table: rows x fixed row height  nowhere (recomputed)             restyle -> paragraph style
image: header pixels + column   nowhere (recomputed), twice:     restyle -> paragraph style
       width                    engine and fragment each lay
                                the run out again
formula: rendered image         MathImages cache                 restyle -> paragraph style
embed: the pane's own layout    embedHeights[collection|view]    callback -> cache -> restyle
properties: the grid            styler.titleGap                  restyle of line 0 -> paragraph spacing
```

and then four more steps, each on its own schedule:

1. the restyle is an attribute edit of the text storage, so TextKit 2 invalidates the paragraph's layout;
2. the viewport lays out again on the next layout pass, **only for what is in the viewport**;
3. the text view's frame (Mac) or content size (iPhone) follows that viewport layout;
4. the overlay views are placed one run-loop turn later (`setNeedsOverlayLayout`, `BitTextView+Shared.swift:180-187`),
   from `fragmentFrame(at:)`.

### 1.2 The cause: geometry has no owner, and five things stand in for one

The family is not one bug. It is what happens when a block's height is a side effect of text attributes, and when the
only way to say "this changed" is to restyle. Five faults follow from that; every symptom in this family is one of
them.

**R1. A measured height is pushed through a cache, and the cache's key is not the block.** [read]
`embedHeights` is keyed by `"<collection>|<view>"` (`EditorEngine.swift:206`), written by a closure that captured the
key and the width when it was installed (`BitTextView+Mac.swift:260-263`), and re-measured only when the key is
missing (`:264`). The view pushes; the host never pulls. So the reserved height is whatever was last pushed under that
key, by whichever closure was installed at the time. Bug 1 is exactly this (1.3).

**R2. "Redraw this" is spelled "restyle this", and a restyle invalidates layout.** [read]
An image that finished decoding (`EditorEngine.refresh(source:)`, `:603-607`), each of the 12 frames of its fade-in
(`:574-580`), each of the 8 frames of the marker fade (`applyFade`, `:681-695`), a formula that arrived (`:592-599`),
and every caret move (`flush`, `:123-129`) all rewrite attributes that do not change, to make TextKit redraw. Each one
throws away the paragraph's layout. That is the "about 30 height changes on a first scroll" of an image page: nothing
changed size; the fragments were invalidated, estimated, and laid out again.

**R3. Layout outside the viewport silently goes back to estimates, and nobody notices.** [read]
`FullLayoutScheduler` lays out the whole page once, then `isComplete` stays true forever (`FullLayout.swift:29-33`).
It restarts only on load, a theme change and a width change (`EditorEngine.restyleAll`, `BitTextView+Shared.swift:163-167`).
Any restyle or edit of lines outside the viewport after that (every embed when one of them re-measures, every
attachment after a decode, a remote body applied by sync, a long paste, an undo of a large deletion, the iPhone's
spelling pass) leaves those paragraphs without layout. Their heights are TextKit's estimates until they scroll into
view, which is the M0 problem (scroll knob jumps, jumps landing on estimates) coming back a paragraph at a time.
`finishLayout(before:)` returns false, so jumps no longer finish the layout first.

**R4. The Mac text view's frame follows the viewport layout, and the viewport is clipped by that same frame.** [likely]
On the Mac the text view is not the scroll view's document. It sits in `EditorDocumentView` with `minSize` zero
(`Apps/Mac/EditorViewController.swift:44-52`), so its frame is exactly as tall as its text. `NSTextView` sizes itself
after a viewport layout, and its viewport is its visible rect, which can't reach past its own frame. On a page shorter
than the window, a block that grows by more than the bottom inset (36 pt) pushes content below the old frame bottom:
that content is outside the viewport, so it isn't laid out or drawn; then the frame grows, and nothing lays the
viewport out again. The code already works around this in two places, which is why it rarely shows:
`wireEngine` pumps the layout twice after the idle layout (`BitTextView+Shared.swift:42-50`, "the height is the
estimate until the viewport lays out again") and `scrollRangeToVisible` sets the frame by hand (`BitTextView+Mac.swift:336-341`).
Bug 2 is the path with no workaround (1.4). The journal's day cells are built the same way, with an 18 pt inset
(`Apps/Mac/JournalViewController.swift:348-353`).

**R5. Overlay views are placed after the frame they belong to, for every block on the page.** [read]
`setNeedsOverlayLayout` defers to the next run-loop turn because placing views inside the viewport layout re-entered
it. The viewport layout runs in the layout phase of a display cycle, so the turn after it is the next frame: when a
line is added above a table, the text moves in one frame and the table in the next. `layoutOverlays` also walks every
table and embed in the document on every viewport layout (each scroll step, each keystroke), looks each one's fragment
up, re-installs its closures and, on the Mac, clears spelling state over each table's range
(`BitTextView+Mac.swift:293-317`). Views exist for every block of the page, on screen or not, and a
`MacCollectionPane` builds all four of its views (table, list, gallery, calendar) whichever one it shows
(`CollectionPane+Mac.swift:118-122`).

Two smaller faults make the same family worse:

- **The same geometry is computed in several places.** An image run is laid out by the engine for the reserved height
  and the decode size (`EditorEngine.swift:483-490`), again by the fragment for drawing (`BitLayoutFragment.swift:189`),
  and again for hit testing and Quick Look (`BitTextView+Shared.swift:127`, `BitTextView+Images.swift:94`). They agree
  only while `containerWidth`, the delegate's copy of it and `Attachments.describe` all return the same thing at all
  four moments. A blob that lands between a restyle and a draw gives the fragment a different layout from the height
  the styler reserved.
- **The reserved line and the view's frame use different sources.** `embedFrame` sizes the pane from the cache
  (`BitTextView+Shared.swift:221-226`) and the styler reserves from the same cache at a different time; a table's view
  is sized from the row count while the reserved line was styled from the row count at the last restyle.

### 1.3 Bug 1 (embed height), traced [read]

"Winter reading" has two embeds of the same collection: `view=gallery`, then `view=table`. The default views' ids are
their kind names (`CollectionViews.swift:114`), so the keys are `shelf|gallery`, `shelf|list`, `shelf|table`.

Switching the first embed from gallery to list:

1. the switcher calls `onChangeView` (`CollectionPane+Mac.swift:641`), which rewrites the block's text
   (`BitTextView+Mac.swift:272-278`);
2. `flush` restyles the block and reserves `embedHeights["shelf|list"]`, which is missing: 120 pt;
3. `layoutEmbeds` runs on the next turn. It reuses the pane (same collection, `:248`) and sets `fixedViewId`
   (`:257`). That reloads the pane, which calls `onHeightChange` (`CollectionPane+Mac.swift:36`, `:384`), **and the
   closure installed is still the one from the last pass, holding the key `shelf|gallery`**. The list's height is
   stored under the gallery's key;
4. the new closure is installed with the key `shelf|list`; the key is missing, so it measures. The list is right.

Switching back from list to gallery:

1. `flush` reserves `embedHeights["shelf|gallery"]`: the list's height, stored there in step 3 above;
2. `layoutEmbeds` sets `fixedViewId`; the old closure stores the gallery's height under `shelf|list`;
3. the new closure has the key `shelf|gallery`, which **exists**, so nothing measures.

The gallery now sits in a list-sized line, and the pane's frame is list-sized too (`embedFrame` reads the same cache).
`MacCollectionPane` doesn't clip, so the gallery draws past its frame, over the paragraph and the second embed. Every
switch after that reserves the previous view's height. Undo of a view change takes the same path.

Other triggers of the same fault, none reported yet:

- **The page width (Aa: narrow, standard, wide) or a narrow window with a gallery embed.** [read] A gallery's height
  depends on the width (`galleryHeight`, `CollectionPane+Mac.swift:556-561`). The closure holds the old width, and
  nothing re-measures an existing key, so the reserved height is the old width's.
- **Two embeds with the same collection and view** share one key and one height. Harmless today because they measure
  the same; it stops being harmless as soon as an embed has any per-block state (a fold, a filter, a row cap).
- **iPhone:** the embed view is recreated when the key changes (`BitTextView+iOS.swift:340-344`), so this exact path
  can't happen there. The width one can: rotation, and an iPad later, re-measure nothing.

### 1.4 Bug 2 (image line reveal), explained [likely]

What the code does when the caret leaves the image's line on "Photos and files": `flush` restyles the run back to a
drawn block, so the line grows from 24 pt to the image's height, about 430 pt
(`EditorEngine.swift:139-141`, `:479-490`). The other direction (reveal) shrinks it. The report says reveal works and
hide leaves everything below blank, while the image itself draws.

That shape is R4. The page is short. After the reveal, the text is about 520 pt tall and the frame shrinks to it.
After the hide it needs about 910 pt. The viewport layout that follows the restyle runs inside the 520 pt frame: the
image's fragment starts inside it, so it is laid out, and it draws whole because views don't clip on macOS. The
gallery's text line, the gallery and the PDF chip now start below 520 pt: outside the viewport, not laid out, not
drawn. The frame then grows, the document view grows with it, and nothing asks for another viewport layout. Clicking
the image again shrinks the page and everything shows; clicking away breaks it again. "Can't get them to appear
together."

What I could not observe is the last step: whether AppKit lays the viewport out again after it resizes the text view
itself. The two workarounds already in the code say it doesn't. Three checks, none needing a build, settle it:

| Check | If R4 is the cause |
|---|---|
| Reproduce, then resize the window by a few points, or scroll | everything below appears |
| Add 60 lines of text under the PDF chip (the page becomes taller than the window), reproduce | no blank |
| Make the window short enough that the page scrolls before the click, reproduce | no blank |

If none of the three holds, the second candidate is that the fragments below keep stale positions because the marker
fade edits the storage on each of the next eight frames (R2) while the viewport is settling. Reduce Motion turns that
fade off (`EditorEngine.swift:152`): reproduce with Reduce Motion on; if the blank is gone, it is that. The first fix
in the plan (3.1, step A) covers both.

A logging experiment for the build that follows, on a scratch store: in `textViewportLayoutControllerDidLayout`, log
`frame.height`, `visibleRect`, `textLayoutManager.usageBoundsForTextContainer`, the viewport range's end offset and
the document length. With R4, the line after the hide shows a viewport range that ends at the image's line while
`usageBounds.maxY` is larger than `frame.height`, and no further line until the next event.

### 1.5 Every trigger path I found

"Blank or clipped below" is R4 (Mac, pages shorter than the window, and journal days). "Overlap or gap" is R1 or the
duplicated geometry. "Knob jump" is R3. "One-frame tear" is R5. "Churn" is R2.

| Trigger | Where | What can go wrong | Fault |
|---|---|---|---|
| Embed switches view, or its undo | `BitTextView+Mac.swift:257-264` | previous view's height reserved; pane overflows | R1 |
| Page width changes, window narrower than the column, rotation | `BitTextView+Mac.swift:260-264`, `+iOS.swift:345-356` | gallery or list embed keeps the old width's height | R1 |
| Embed rows arrive after the idle layout finished | `CollectionPane+Mac.swift:336-385` | block grows; content below blank on a short page | R4 |
| Caret leaves an image run or a display formula | `EditorEngine.swift:139-141` | line grows by hundreds of points; blank below | R4 |
| Properties appear or grow (first property, a row follows its collection's schema) | `EditorEngine.swift:184-193` | title spacing grows by 30 pt and up; blank below | R4 |
| A blob lands (download) | `EditorEngine.swift:566-586`, `Attachments.swift:48-53` | the 4:3 placeholder becomes the real shape: a jump, and blank below when it grows | R4, R2 |
| A formula renders | `MathImages.swift:66-74` | reserved height goes from `2 x size` to the real one | R2, R4 |
| Image decoded; fade-in | `EditorEngine.swift:573-583` | 13 restyles per image, layout thrown away each time | R2 |
| Caret moves through plain text | `EditorEngine.swift:123-129` | the old and new lines restyle and lay out although nothing changes | R2 |
| Marker fade | `EditorEngine.swift:669-695` | 8 layout invalidations for a color | R2 |
| Sync applies a remote body; long paste; undo of a large deletion | `PageSession.swift:150-158`, `BitTextView+Mac.swift:180-190` | one replacement from the first to the last difference; everything between is restyled; off-screen part is estimated again; blank below on a short page | R3, R4 |
| iPhone spelling pass after load | `BitTextView+iOS.swift:456-461` | restyled lines off screen lose their layout | R3 |
| `invalidateEmbeds`, `restyleAttachments` | `EditorEngine.swift:395-400`, `:434-439` | every embed or image of the page restyled, wherever it is | R3 |
| Any height change above a table or embed | `BitTextView+Shared.swift:180-187` | the view follows a frame late | R5 |
| Scrolling a page with many tables or embeds | `BitTextView+Mac.swift:231-235` | all blocks walked every frame | R5 |
| Remote edit adds or removes a table above another | `BitTextView+Mac.swift:299-310` | table views are matched by index, so a cell being edited gets another table's data | R5 |
| Image cache cleared (`> 300` decodes or `> 120` prepared) | `Attachments.swift:74`, `:110` | visible images fall back to skeletons and nothing asks for them again until their line restyles | R2 |
| Editor closed during an image fade; two editors showing one image | `EditorEngine.swift:574-583`, `Attachments.swift:125-145` | the fade fraction is global and stays below 1, or one editor is never told it reached 1: the washed-out image | R2 |

### 1.6 Do perf-a's likely fix points treat the cause?

- **`embedHeights` / `invalidateEmbeds` around `BitTextView+Shared.swift:213`, and the pane's `onHeightChange`.**
  Reading the key at call time (or re-measuring in every `layoutEmbeds` pass) fixes the reported switch. It treats one
  trigger of R1. The width triggers remain unless the measurement is pulled on every pass, and the design keeps a cache
  between the view and the line it sits in. It is still worth doing first, because it is ten lines and it removes the
  reported bug (3.1, step B); the cause goes away in step E.
- **Anything in the same area for the image bug** would be a symptom fix. The image path doesn't touch `embedHeights`;
  its cause is R4, in how the Mac text view is hosted and how its frame follows layout.

---

## 2. Findings, ranked by how much they hurt

Size: **E** easy (a contained change, under an hour), **I** intermediate (one file or one mechanism, needs care),
**H** hard (touches how the editor lays out; mine). Risk is the chance of breaking something that works.

### A. Things the owner sees as broken

| # | What the owner sees | Where | Cause | Fix | Size | Risk |
|---|---|---|---|---|---|---|
| 1 | Mac: after clicking away from an image, everything below it is blank | `EditorViewController.swift:44-52`, `BitTextView+Mac.swift:216-219` | R4 [likely] | One geometry funnel after any reserved-height change: ensure layout from the changed line, lay out the viewport, sync the frame, lay out once more. Then remove the condition: override `viewportBounds(for:)` (public on `NSTextView` since 27, `NSTextView.h:506`) so the viewport is the scroll view's visible rect, not clipped by the text view's own frame | H | Medium: scroll benches must stay at 0 height changes |
| 2 | Mac: an embed keeps the last view's height; the gallery draws over what follows | `BitTextView+Mac.swift:257-264` | R1 [read] | Hotfix: install the closure before setting `fixedViewId`, and measure on every pass (it is arithmetic), not only for a missing key. Real fix in step E | E, then H | Low |
| 3 | iPhone and Mac: the page wobbles up and down while a table, gallery or embed scrolls sideways | `TableView+iOS.swift:41-45`, `CollectionBlockView.swift:69-73`, `BitTextView+iOS.swift:312-323`; Mac `TableView+Mac.swift:61-69`, `CollectionPane+Mac.swift:271-279` | The inner scrollers lock their own direction, but nothing stops the text view's pan from running at the same time. `gestureRecognizerShouldBegin` lets every pan through over a table or embed [read]; whether the Mac wobbles is [check] | iPhone: decide the axis once, when the pan begins. The text view's pan doesn't begin when the touch is on a sideways scroller that can scroll and the velocity is mostly horizontal; the inner pan doesn't begin when it is mostly vertical. Mac: a small `NSScrollView` subclass that decides at `phase == .began`, forwards a vertical gesture (and its momentum) to the next responder and drops the vertical part of a horizontal one | I | Low |
| 4 | iPhone: Settings and Aa look like washed-out gray glass in dark mode at the medium detent | `Sheets.swift:140-159`, `PageSettingsSheet.swift:27`, `:154`, `LibraryViewController.swift:153-172`, `SettingsView.swift:170-186` | A sheet at a partial detent is glass on iOS 27, so the root's `.systemBackground` and the cards' `.secondarySystemBackground` composite over the blurred page (the committed screenshots show it: `design-pass/screenshots/iphone-aa-dark-after.png`, `iphone-settings-dark-after.png`). Aa is also undimmed (`largestUndimmedDetentIdentifier`), so the page's text shows through its controls [read] | Give both an opaque system sheet: Settings as a stock inset-grouped list on `systemGroupedBackground`; Aa rebuilt as the same kind of list (font, width, share, counts as rows and a footer) instead of hand-made cards. Test whether an opaque root background alone is honored at a partial detent on 27 before rebuilding. Keep Aa undimmed only if the opaque version still reads well | I | Low |
| 5 | iPhone: the image viewer doesn't close on swipe down | `PageHost.swift:67-85`, `:113-147` | `QLPreviewController` presented `.fullScreen` with a stand-in transition view [read] | `preferredTransition = .zoom` with the stand-in as its source (the gallery already does this), which brings swipe-down and pinch dismissal; fall back to the default presentation style, which Quick Look dismisses itself. Land back on the image the viewer ended on | I | Low |
| 6 | Korean (Nanum) reads lighter than Latin (New York) | `BitFonts.swift:112-116` | Nanum Regular's stems are 69 % of New York's at the 0.93 scale (perf-a's measurement) | See 4.6. perf-a's commit (`ffbffe1`, one cut heavier) is acceptable as an interim only if the measurement there supports it; I expect it to overshoot in body text | I | Low |
| 7 | A late image stays washed out under its placeholder | `EditorEngine.swift:566-586`, `Attachments.swift:122-146` | The fade's progress is a global number per image, driven by one editor's timer, and each frame is shown by restyling. Three ways to freeze it [read]: the editor goes away mid-fade (the number stays below 1 for the life of the app, and the 60 Hz timer is never invalidated); a second editor showing the same image redraws mid-fade and is never told about the end; composition defers the last restyle | Make the fade a function of time (store when it began; drawing computes the fraction; after 0.2 s any draw is opaque) and redraw without restyling. Better, with step F: the image is a layer and the fade is a `CABasicAnimation` | I, or free with H | Low |
| 8 | Images turn back into skeletons and stay that way [check] | `Attachments.swift:74`, `:110` | Both caches clear themselves completely at a count, and only a restyle asks for a decode | Byte-bounded least-recently-used caches; the draw path notes a miss so the engine re-requests | I | Low |

### B. Things that are wrong but quieter

| # | What the owner sees | Where | Cause | Fix | Size | Risk |
|---|---|---|---|---|---|---|
| 9 | Tables, embeds and the properties grid trail the text by a frame when a line is added or removed above them | `BitTextView+Shared.swift:180-187` | R5 [read] | Place overlays in the same pass as their fragment: from `configureRenderingSurfaceFor` (overridable since 27, `NSTextView.h:503`) or in `layout()` / `layoutSubviews` after `super` | H | Medium |
| 10 | The scroll knob jumps again after a sync merge, a long paste or a big undo on a long page; ⌘↓ lands short | `FullLayout.swift:29-33` | R3 [read] | Track invalidated ranges and lay them out again in idle slices (the scheduler already has the slicing); a jump finishes them first | H | Low |
| 11 | First scroll of an image page hitches (iPhone: 12 % of steps over 8.3 ms) | `Attachments.swift:59-78`, `BitLayoutFragment.swift:199` | The crop, scale and corner rounding (`.high` interpolation) run on the main thread inside the first draw of each image at each size; an image being resized re-renders every frame; all images of a page decode at open, at full size, with caches bounded by count (a 48-image page is about 285 MB decoded plus up to 540 MB prepared) [read] | Produce the final bitmap in the decode task (it knows the target size); request by viewport, not by page; byte bounds | I | Low |
| 12 | A selection across an image, table or embed shows nothing on it | `MarkdownStyler.swift:110-135` | The block's characters are 0.01 pt wide, so the selection highlight has no width [read] | Tint the block when the selection covers its line (the fragment knows; an overlay view gets a selected state) | I | Low |
| 13 | Clicking an image's line makes the image disappear and the page jump by its height | `EditorEngine.swift:479-482` | Reveal replaces the block with its source [read] | Keep the block and show the source above it: the source line at normal height, the block in the paragraph spacing after it (the title accessory already reserves room that way). The page moves by one line instead of 400 pt. Same for display math | H | Medium |
| 14 | Callouts show as a plain quote with `[!tip]` as text; highlights (`==x==`) show their marks | `MarkdownStyler.swift` (no case), `Dialect.swift:19` | Print and share pages render them; the editor doesn't [read] | Style both in the editor (4.5) | I | Low |
| 15 | A multi-line quote has a dashed bar; nested quotes don't nest | `BitLayoutFragment.swift:101-106`, `MarkdownTypes.swift:18` | Each line draws its own inset bar; `.quote` has no depth [read] | 4.3 | I | Low |
| 16 | Arrow keys through a long paragraph restyle and lay it out on every move | `EditorEngine.swift:123-129` | R2 [read] | Skip the restyle when the set of revealed markers and the revealed block are unchanged | E | Low |
| 17 | Mac gallery cards are slightly soft | `CollectionPane+Mac.swift:1250` | Decoded for 176 pt; cards fill the row and are about 216 pt wide [read] | Decode for the card's real width | E | None |
| 18 | Borders that don't follow a light/dark switch until reconfigured | Mac `CompletionController.swift:260`, `RevisionDiff.swift:243`, `PagePopovers.swift:464`; iPhone `BitTextView+iOS.swift:769`, `PDFExport.swift:208`, `:233` | `cgColor` taken once [read] | Set in `updateLayer` / on trait change | E | None |
| 19 | The sidebar reloads whole on every tree change | `SidebarViewController.swift:175` | `reloadData`, then expansion and selection restored [read]; flicker or lost hover is [check] | Apply the difference (insert, remove, move, reload rows) | I | Medium |
| 20 | A remote edit that adds a table above one being edited swaps the cell's contents | `BitTextView+Mac.swift:299-310`, `+iOS.swift:274-286` | Table views are matched to blocks by index [read] | Match by block identity (step E) | H | Low |
| 21 | The properties grid may be hidden on a page that is only a title | `BitTextView+Shared.swift:201` | The grid hangs off line 2 [check] | Reserve under line 1 when there is no line 2 | E | Low |
| 22 | Typing next to a code fence scans the whole text | `EditorEngine.swift:340-361` | `nearTable` counts fences; `staleTableLines` enumerates `.bitTable` over the storage [read] | Only for `bit-view` fences | E | None |
| 23 | Every keystroke rebuilds the block index for the whole page | `EditorEngine.swift:319-325` | One pass over all lines per edit [read]. Inside the 3 ms today; it grows with the page | Update incrementally from the changed lines | I | Medium |
| 24 | Mac embeds build four views each and exist for the whole page | `CollectionPane+Mac.swift:118-122` | [read] | Build the shown kind lazily; with step D only blocks in the viewport have views | I | Low |
| 25 | Row and embed menus say "Copy Link" for two different things | `CollectionPane+Mac.swift:816-821` (a markdown page link), `Sheets.swift:81-86` (the share URL) | [read] | One name each: "Copy Page Link" and "Copy Share Link"; this is also the "link copy component" on the design-review list | E | None |

Typography and optical findings are in section 4, because they come with values.

---

## 3. Fix plan

Order matters: A and B remove the two reported bugs with small changes; C to F remove the causes; the rest is
independent. Every step names what proves it. The benches are the existing ones (`tools/README.md`, `-BitBench`), on
scratch stores, one heavy build at a time.

### 3.1 Mine (hard)

**A. One funnel for "a block's height changed" (bug 2).** A single method on the text view, called after every
restyle that changes a reserved height (the engine already knows: `blockMode` returned a different height) and after
`titleAccessoryHeight`: ensure layout from the changed line to the end of the viewport, lay out the viewport, sync the
frame (Mac), lay out once more if the frame changed, then place overlays. Then the Mac `viewportBounds(for:)` override
so the viewport reaches the bottom of the scroll view's visible area whatever the text view's frame is.
*Proof:* the three checks of 1.4 before, to confirm the cause; after: a new check `-BitShow reveal` on "Photos and
files" that puts the caret on the image line, moves it away, and logs the viewport range's end, `usageBounds.maxY`,
`frame.height` and the number of fragments drawn below the image (must be 3 blocks, frame = usage + insets), in a
window taller than the page and in one shorter; the same check on "Winter reading" after a view switch and on a page
whose first property is added; `scroll`, `imagescroll`, `journal` benches unchanged (0 height changes on the long
note).

**C. Redraw without restyling (R2).** A display-only invalidation for a line: on the Mac `setNeedsDisplay` over the
fragment's rect; on iPhone try `invalidateRenderingAttributes(for:)` first, then, behind a class check with the
restyle as the fallback, the fragment's own view. Use it for decodes, formulas whose size didn't change, the image
fade (time-based, finding 7) and the marker fade.
*Proof:* `imagescroll` first sweep: height changes from about 30 to 0; `EditorEngine.Stats.restyles` during a fade
stays flat; `-BitDelayImages 2` with the editor closed mid-fade, and with a split showing the same page twice: no
washed-out image; typing p50 unchanged.

**D. Overlays in the same pass, for the viewport only (R5).** Place a block's view when its fragment is configured;
remove it when the fragment leaves the viewport (keep a small reuse pool). `layoutOverlays` stops walking the page.
*Proof:* a 240 fps screen recording (or `-BitBench vsync` with a table below the caret) of Return pressed above a
table: the table and the text move in the same frame; `pagescroll` on "Big embeds" and a page with 30 tables: p99 no
worse, main-thread time per step down.

**E. One owner for block geometry (R1, the duplication).** A `BlockGeometry` table in the engine: one entry per block
*instance* (identity that survives edits: the block's kind plus an anchor that moves with the text, not its index and
not its content), holding the height, the laid-out rects and the width they were computed for. The styler reads it;
the fragment draws from it; hit testing and Quick Look read it; views are matched to it. Measured blocks are pulled:
the table asks the view for its height at the current width when the width or the content version changed.
`embedHeights`, the delegate's `attachmentWidth` copy and the four `AttachmentLayout.layout` call sites go away.
*Proof:* a unit test of the table (identity across insertions above, a view switch, undo); `-BitShow reveal` on
"Winter reading" through gallery, list, table and back, at each page width; a remote edit that inserts a table above
one whose cell is being edited (two scratch instances on `wrangler dev`): the edit stays in its table.

**F. Reveal keeps the block; images as layers.** Finding 13, then the image and formula drawing moves from the
fragment's `draw` into layers owned through D (decode and fade stop involving the text system at all). This is the
step with the most behavior change; it comes last and can be dropped without losing A to E.
*Proof:* the page height changes by one line height on reveal (logged); caret, selection and Korean composition on
the revealed line (`realinput.swift ime` next to an image line); `imagescroll` first sweep dropped frames.

**G. Exact layout after edits (R3).** The scheduler takes ranges.
*Proof:* on the long note, apply a remote body that changes line 3 and line 900 (`bit --database … update_page`),
then `scroll`: 0 height changes; ⌘↓ lands on the last line.

**H. Per-script weight for Korean (4.6),** if the measurement says the cut swap overshoots.

### 3.2 For Opus (easy and intermediate), in this order

1. **B. Embed height hotfix** (finding 2): closure before `fixedViewId`, measure every pass, on both platforms.
   Proof: the "Winter reading" switch sequence in a `-BitShow` check that logs reserved against fitting height.
2. **Sideways scroll lock** (finding 3), iPhone then Mac. Proof: a scripted diagonal drag over a wide table and a
   gallery embed (agent-device on the Simulator): the page's `contentOffset.y` doesn't change while the inner offset
   does, and a mostly vertical drag starting on the table scrolls the page from its first point. Mac: first record
   whether it wobbles at all (log both scroll views' origins during a trackpad swipe).
3. **Sheets** (finding 4). Proof: eight screenshots (Settings and Aa, light and dark, medium and large).
4. **Image viewer** (finding 5). Proof: swipe down and pinch close it; it lands on the image it ended on, after paging.
5. **Caret-move restyle skip** (finding 16). Proof: `caret` bench; `Stats.restyles` over 200 arrow keys in plain text
   is 0; marker reveal and fade unchanged (the `ime` and `clicks` scripts).
6. **Typography values** (section 4): list indent and marks, quote bar, chips, code block, rule. One commit each,
   with before/after screenshots at the three sizes, Korean and Latin, light and dark (`-BitSnapshot`).
7. **Callouts and highlights in the editor** (finding 14).
8. **Image pipeline** (findings 8 and 11): final bitmap off the main thread, byte-bounded caches, miss re-requests.
   Proof: `imagescroll` and iPhone `pagescroll` on "Photos"; resident memory after opening a 48-image page.
9. **Selection tint over blocks** (finding 12).
10. Small ones: findings 17, 18, 21, 22, 25; then 19, 23, 24.

### 3.3 Second pass over what I only searched

The screens listed at the top as searched, not read, get the same four checks (layout and sizing, drawing, light and
dark parity, native craft) from an Opus agent with the app running: screenshot each in light and dark at two widths,
resize while data changes, and read the layout code against the screenshots. Its findings join this list. I would
review them rather than have them fixed blind.

---

## 4. Typography and optical details, with values

Sizes below are for the Mac body size 16 and the iPhone's 17; everything scales with `bodySize` as today. Where I
give a number in em, 1 em is the line's font size. Measurements of the current state come from the code and from
`research/m0/screenshots/mac-ny-light.png` and `research/design-pass/screenshots/mac-after-page-light.png`.

### 4.1 List marks: one text edge

Today the text after a bullet starts 20 pt in, after a number 26 pt, after a checkbox about 35 pt
(`MarkdownStyler.swift:436-455`; the task slot is the natural width of `- [x] `, which is wider than its 1.7 em
minimum). Three edges in one list, and the checkbox sits about 20 pt from its text. Item 10 of a numbered list starts
2.6 pt further right than item 9, because the slot grows with the numeral.

Proposed:

- **One list indent for all three: `round(1.75 em)`** (28 pt Mac, 30 pt iPhone). Nested levels add the same amount.
- **Marks sit against the text, a fixed gap before it: `round(0.5 em)`** (8 pt).
  - Bullet: center at `indent - gap - radius`. Radius stays `max(2.2, 0.15 em)`.
  - Numeral: right-aligned so its period ends at `indent - gap`; tabular figures, so 9 and 10 share the edge.
    Implement as a first-line head indent of `indent - width(numeral + ". ")` instead of a trailing kern.
  - Checkbox: right edge at `indent - gap`. Side stays `round(0.95 em)` (15 pt, 16 pt).
- **The task marker's characters are set at 0.72 em in both states**, so `- [ ] ` is about 25 pt wide and fits the
  slot. The rule "nothing reflows when the caret arrives" holds; the revealed marker is small and tertiary, which
  suits a marker.
- **Vertical: center on `baseline - 0.37 em`,** for bullets and checkboxes. Today it is the middle of the cap height
  (0.352 em for SF); Hangul's visual middle is nearer 0.39 em, so the box sits a little low beside Korean. 0.37 em
  splits the difference and is within half a point of both at 16 pt.
- **Snap the checkbox to device pixels** (origin rounded to `1 / scale`): its y is fractional today
  (`EditorTheme.swift:148-151`), which gives the top and bottom strokes different weights.
- Unchecked stroke: 1.3 pt today; **1.5 pt** in the tertiary label color reads as a control, not a hairline. Corner
  radius 0.28 of the side, continuous if drawn as a layer.

Proof: one snapshot page with bullets, numbers 1 to 12 and tasks, nested two levels, at body 15, 16, 17 and at the
title size, in Korean and Latin, wrapped lines included; a script reads the left edge of the text on each line from
the PNG (first inked column) and the vertical center of each mark against the x-height band.

### 4.2 Wrapped lines

They already indent under the text (`headIndent = indent + slot`). With 4.1 they indent under the shared edge.

### 4.3 Blockquote bar

Today: 3 pt wide, `separatorColor`, 2 pt short at each end, drawn per line (`BitLayoutFragment.swift:101-106`). On
white it is close to invisible (both screenshots), and two quoted lines in a row show two bars with an 8 pt gap.

Proposed:

- Width **3 pt**, color **the tertiary label color** (about 26 % in light, 30 % in dark), corner radius 1.5 pt.
- **One bar per run of quote lines.** The styler marks each quote line first, middle, last or only; a middle line's
  bar spans the whole fragment including its paragraph spacing; the ends are rounded and inset 3 pt.
- Bar at x = 0 to 3; text at **`round(1.0 em)`** (16 pt): a 13 pt gap. Keep.
- **Nesting:** `> >` gets a second bar at x = 16, text at 32. The parser needs a depth on `.quote`.
- A revealed `>` replaces the bar on that line only (today's rule); the run's other lines keep theirs.

### 4.4 Chips (dates, inline code) and tags

Today a chip's fill extends 4 pt past its glyphs on each side (`BitLayoutFragment.swift:134-136`) without reserving
that room, so it covers the space before it and touches the word (the date chips in both screenshots).

Proposed:

- **Reserve the padding:** kern of 5 pt after the last hidden character before the chip and after the chip's last
  glyph; fill from `x0 - 5` to `x1 + 5`. The chip then has a normal word space outside it on both sides.
- Height `ascent + descent + 2` of the chip's font, radius **5 pt** (continuous), as today.
- Date chips: SF semibold at 0.84 em, **monospaced digits** (two dates stacked in a task list line up), accent text
  on accent at 12 %. In dark mode raise the fill to **18 %**; 12 % of the accent on black nearly vanishes.
- Inline code: SF Mono at 0.88 em on `quaternarySystemFill` is too faint to read as a chip in light mode; use
  **`tertiarySystemFill`**.
- Baseline: unchanged; digits sit optically centered in the chip already (box center 0.355 em, digit center 0.35 em).

### 4.5 Code blocks, callouts, rules

- **Code block** (`MarkdownStyler.swift:457-461`, `BitLayoutFragment.swift:94-100`): the fences always show, the
  background has square corners, and the next paragraph touches it (spacing 0). Proposed: fence lines keep their
  height and hide their text when the caret is outside the block (no reflow), so they become the block's top and
  bottom padding; the language shows as a small tertiary label at the top right; background radius **8 pt** on the
  run's outer corners (same first, middle, last marking as quotes); **0.5 em** of spacing before the first and after
  the last line; side inset stays 12 pt.
- **Callout:** a quote whose first line is `[!kind] Title`. Proposed: the bar in the kind's color (note: accent; tip:
  green; warning: orange; important: red; all the system colors), a tinted background at 8 % (12 % in dark) with the
  code block's radius, the kind's SF Symbol at 0.9 em in the bar's color in place of `[!kind]`, the title semibold.
  The source shows when the caret is on the first line.
- **Rule:** 1 pt at `y + 0.5` (`BitLayoutFragment.swift:107-112`), which blurs across two pixels at 1x. Use
  `1 / scale` thick on a pixel boundary, `separatorColor`, with 0.5 em above and below.
- **Highlight** (`==x==`): the marks hide; background the system yellow at 30 % (40 % in dark), radius 3 pt, no
  padding reserved (it is text, not a chip).

### 4.6 Nanum and New York at one weight

perf-a's commit maps New York up to weight 500 to Nanum **Bold** and 600 and up to **ExtraBold**, from stem widths:
Regular 69 % of New York's, Bold 92 %, against 83 % for Apple's own SF and SD Gothic pairing.

My review:

- The diagnosis is right: Regular is too light at the 0.93 scale.
- The target is the question. Hangul packs more strokes into each em than Latin, so for the two to look the same
  gray, Hangul's stems have to be thinner than Latin's. Apple's 83 % is that. By the commit's own numbers Regular
  (69 %) is 14 points under and Bold (92 %) is 9 points over. I expect Korean body text in Bold to read darker than
  the English beside it, less wrong than before but wrong the other way, and most visibly in long Korean paragraphs.
- Hierarchy narrows: body Bold, strong and headings ExtraBold. Bold-in-body survives as one step; a heading inside
  Korean text no longer differs from strong text by weight, only by size.
- Small sizes suffer: footnote numbers (0.72 em, semibold) and captions (0.8 em) in ExtraBold or Bold fill in.
- It reaches everything that uses `BitFonts`: table cells, collection titles, the properties grid.

What I would do instead, no font file touched: keep Nanum **Regular** for weights up to 500 and add weight to Hangul
only, with a stroke on Hangul runs (`strokeWidth` negative, so fill and stroke; stroke color the text's). To move
69 % to about 83 % at 17 pt the stems need about 0.17 pt, which is `strokeWidth = -1.0` (percent of the font size);
the styler adds it to Hangul ranges in New York text (a UTF-16 scan per line; lines without Hangul skip). For 600 and
up use Nanum Bold as before the commit, with a smaller stroke if the measurement asks for one. This is a per-script
attribute, so it costs attribute runs; the typing bench decides whether it is affordable.

The measurement that decides between the two (a standalone Core Text script that draws into a bitmap, no app build):
set the same mixed paragraph (Korean sentences and English sentences alternating, 17 pt and 16 pt, light and dark) in
(a) the base, (b) perf-a's map, (c) Regular with strokes of -0.6, -1.0 and -1.4, and (d) SF with SD Gothic as the
reference. For each, the mean ink coverage of the Korean lines over that of the Latin lines. Pick the setting whose
ratio is closest to (d)'s. Then the owner looks at the two closest side by side on both devices.

### 4.7 Smaller things

- **Hanging heading marker** (Mac): gap `round(0.35 em)`, medium weight, tertiary. Fine.
- **Title and heading tracking:** -0.022 em and -0.012 em on top of the system font's own tracking
  (`MarkdownStyler.swift:73-74`). Fine for Latin; check a Korean title, where the same tightening closes Hangul up.
- **Blank lines** are 60 % of a line; the caret is made full height. Fine.
- **Captions:** 0.8 em, secondary, centered under the image. Fine.
- **Table rows:** 1.9 em, text 0.94 em. Cells never wrap; a long cell truncates. By design.
- **Mac gallery and bookshelf cards:** a text-only card shows two lines at the top of a 112 pt area and nothing else
  until the title (`research/m4/screenshots/mac-bitview-gallery-light.png`). Either fill the area (five lines, a
  fade at the bottom) or shrink text-only cards to the text. Radius 10 without the continuous curve; iPhone uses 12
  continuous. Use 12 continuous on both. This belongs to the design review that is already planned.

---

## 5. Architecture recommendation

### 5.1 Keep the storage rule; change who owns geometry

The storage is the exact markdown and markers hide with attributes. That rule is what makes caret, undo and Korean
composition map one to one, it has held through nine milestones, and none of this family comes from it. Keep it.

What should change is that a block's size and place are a by-product of paragraph attributes, restated in a cache, a
delegate copy and three layout calls. The recommendation is **steps A to G above, in that order**: one funnel, display
without restyle, overlays placed with their fragments and only in the viewport, one geometry table keyed by block
instance, exact layout kept after edits. That removes R1 to R5 as classes, not as instances.

### 5.2 The candidates, weighed

**Real `NSTextAttachmentViewProvider`s.** The original plan (`research/appkit-uikit.md`, lines 17, 37, 177) and the
27 SDK supports it properly now: `registerTextAttachmentViewProviderReusePolicy` keeps views alive across scrolling
and edits (`NSTextView.h:59-61`, `:500`). TextKit would own each view's life and place it in the layout pass, and the
height would be pulled from the provider during layout, which is the single source of truth this audit asks for.
The cost is in the storage rule: an attachment needs an attachment character, and the storage has none. The way in is
the content storage delegate returning a display paragraph whose first character is the attachment (same length, so
offsets still map). That is a second representation of every block line, it puts a character with its own caret,
selection and deletion behavior where today the caret is kept out by hand, and it has to be proven against Korean
composition, find, undo and the spelling checker on both platforms. I would not start here. It is the right second
step for **tables and embeds** if step D turns out to need more hand-holding than expected, and it deserves a
two-hour spike before D: one embed as a view provider on the Mac, with the caret, selection, undo and a view switch
exercised. If the spike is clean, D and half of E become "let TextKit do it".

**Custom layout fragments that own their height.** A fragment can't set its own frame; `layoutFragmentFrame` comes
from the typesetter. A fragment can draw more than its frame (`renderingSurfaceBounds`), which is how the current
design already draws, but it can't make room. So the height has to come from the paragraph (line height, or
paragraph spacing as the title accessory does) or from an attachment. There is no third option in the public API.
What a fragment *can* own is the lookup: the fragment asks the geometry table for its block's rects and draws from
them, which is step E.

**A single source of truth for block geometry.** Yes; it is step E, and it is the center of the recommendation. It
is plain Swift in the engine, testable without a text view, and every other step leans on it.

**Core Animation for images and formulas.** Yes, as step F. An image as a layer placed with its fragment gets decode,
fade, selection tint, resize preview and the Quick Look zoom source without the text system: the fade is one
animation, a decode sets `contents`, a resize drag changes `bounds`. It also takes the largest draws out of the
fragment's `draw`. The cost is that printing and `-BitSnapshot` (which draw the view into a context) must render
layers too; snapshots already miss layer-backed controls, so check it.

**Private API.** One place could use it: redrawing a fragment on iPhone without a restyle, if
`invalidateRenderingAttributes(for:)` doesn't redraw custom fragment drawing. A class-name check on the fragment's
view with today's restyle as the fallback is contained and cheap to remove. Nothing else in this plan needs it.

**Making the Mac text view the scroll view's document again.** It would remove R4 at the root and bring back
TextKit's own scroll-to-range. The footer, the collection pane under the text and the "click below the text" target
would have to live inside the text view (as overlays after the last fragment, the way the iPhone already does with
its bottom inset, `Apps/iOS/EditorViewController.swift:331-347`). That is a real option and it makes the two
platforms the same shape. I put the `viewportBounds` override first because it is ten lines and reversible; if it
proves fragile, this is the fallback, about two days with the footer and pane moved.

### 5.3 Cost and risk

| Step | Work | Risk | What it buys |
|---|---|---|---|
| A funnel and viewport | 1 day with the checks | Medium (scrolling) | Bug 2 and every "blank below" path |
| B hotfix | 1 hour | Low | Bug 1 as reported |
| C redraw without restyle | 1 to 2 days | Medium (iPhone redraw path) | No layout churn; the washed-out image |
| D same-pass overlays | 2 days, less if the provider spike is clean | Medium | No tearing; views only in the viewport |
| E geometry table | 2 to 3 days | Medium (touches styler, fragment, hit testing) | R1 and the duplicated layout, for good |
| F reveal keeps the block, layers | 3 days | Medium to high (caret and selection on the revealed line) | The calmest editor; drop it if it fights back |
| G layout after edits | 1 day | Low | The M0 guarantee holds after edits too |

Typing must stay at about 3 ms p50 throughout: C and the caret-move skip lower the work per event; E adds a table
lookup per block line; the per-script weight adds attribute runs and is the one to measure.

---

## Appendix A. On one platform only

A list, not a plan. "By search" means I found it by searching both apps, not by reading the screen.

| Feature | Where | The other platform | Should it have it? |
|---|---|---|---|
| A page's subpages listed under its text | iPhone `Apps/iOS/PageChildrenView.swift` | Mac shows them only in the sidebar | Yes (the owner's example) |
| Undo of Move to Trash | iPhone `PageUndo.swift` (shake, three fingers, ⌘Z) | Mac: no undo for trashing a page (by search) | Yes: Edit ▸ Undo, as Finder does |
| Duplicate a page | Mac `MainWindowController.swift:543`, File menu and sidebar menu | iPhone: only views duplicate (by search) | Yes, in the page menu |
| Reading time and the selection's own count | Mac `EditorViewController.swift:305-336` (`updateWordCount`) | iPhone's Aa sheet has characters and words only | Reading time yes; the corner count is a Mac idiom |
| Find in the journal and on a collection page's text | Mac: every editor has the find bar (`BitTextView+Mac.swift:68`) | iPhone: Find in Page only in the page editor (by search) | Yes for collection pages; the journal is debatable |
| New row from an embed; Sort, Group, Filter on an embed | Mac `CollectionPane+Mac.swift` (the full pane) | iPhone's embed has a title menu and header sort only (`CollectionBlockView.swift`) | New: yes. The rest: the collection screen is one tap away |
| A calendar embed as a month grid | Mac (`CalendarGridView`, compact) | iPhone shows the coming dated rows as a list (`CollectionBlockView.swift:115-125`) | Idiom of width; fine |
| Table structure in place (hover +, header menu, column widths) | Mac `TableView+Mac.swift` | iPhone edits cells in place and structure in a sheet; no column widths | Idiom; widths could come with iPad |
| Split view, Open in New Window | Mac `SplitPanes.swift`, `MainWindowController.swift` | none | Mac idioms; iPad later |
| Recent pages as cards | iPhone Library | Mac uses recents only in Open Quickly (by search) | Optional; the sidebar is the Mac's home |
| Link preview on hover | Mac `LinkPreview.swift` | iPhone: touch and hold | Same feature, each platform's idiom |
| Reschedule a task | iPhone swipe, Mac context menu | both | Same feature |
| Heading markers hang in the margin | Mac | iPhone shows them inline | Idiom of width |
| Korean spelling marks | Mac adds to the system checker | iPhone draws its own | Forced by the SDKs |
| Command-line tool, agent socket | Mac | none | Mac idiom |
| Haptics, Home Screen quick actions, keyboard formatting bar | iPhone | menus and shortcuts | Idioms |
| "Copy Link" | Mac rows: a markdown page link; iPhone: the share URL | same name, different thing | Rename (finding 25) |

## Appendix B. What this audit did not settle

- Bug 2's cause is [likely], not proven; 1.4 has the checks.
- Whether the Mac wobbles on sideways scroll; whether an opaque root background is honored in a partial-detent sheet
  on 27; whether `invalidateRenderingAttributes` redraws custom fragment drawing on iPhone. Each has its experiment
  in section 3.
- The exact occurrence of the washed-out image in M9: I found three ways it can happen in code, not which one did.
- Light and dark parity and native craft for the screens I only searched (3.3).
- perf-b had no commits and neither handoff file existed when I looked (`perf-a` had one: the font weight commit).
