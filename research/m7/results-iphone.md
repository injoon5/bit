# M7 results, iPhone half (m7-b)

Date: 2026-11-30. Branch `m7-b` from `m7` (89dad6a), with m7-a's model (`c9708dc`, `db33e91`) and its whole Mac half (through
`df3db40`) merged, so `m7-b` merges into `m7` cleanly. iPhone 17 Simulator (iOS 27.3), Release builds, scratch stores only
(`-BitDatabase` in the app's tmp). At the head the 67 BitKit tests pass and both apps build. Read with [plan.md](../archive/plans/m7-plan.md)
(M7-1 … M7-8) and [results-mac.md](results-mac.md).

## Tally

| Item | Status | Notes |
|---|---|---|
| M6 follow-up: `.md` paste and drop | **Done** | Through the shared `callbacks.importMarkdownFiles`, as on the Mac |
| M7-1 Heading links | **Done** | `[[#` / `[[Page#` in the suggestion strip (live headings); a tap opens the page at the heading, caret at its start; in-page links move the caret |
| M7-2 Link previews | **Done** | Touch and hold a link: the system preview (the page's start, from the heading for a heading link), Open, Copy Link; a tap still opens |
| M7-3 Image width and caption | **Done** (Return-offers-caption skipped, as on the Mac) | A tap selects an image: outline, corner handle with the snaps and a light haptic per snap, edit menu Open / Add Caption (Edit Caption) / Reset Size |
| M7-4 Gallery reorder | **Done** (real drags not driven on the Simulator) | Touch and hold to lift (UIKit drag), drop bar between cells or lines, one undo step "Move Image" |
| M7-6 Revision diff | **Done** | Revert To ▸ a version opens a sheet: the diff, Cancel and Restore |
| M7-8 iOS polish | **Done** (list below) | Small, clearly better fixes; before/after screenshots |
| M7-5 Split view, M7-7 share previews | Not iPhone items | M7-7's card is drawn by the shared `ShareCard` on both apps (m7-a) |

## What landed

**`.md` paste and drop (M6 follow-up).** The text view's paste delegate copies the pasted or dropped file and calls
`callbacks.importMarkdownFiles` (the Mac's callback); `PageHost` sets it to `MarkdownImport.run` under the page (a subpage, a
collection row, top level from a daily note), and the links go in on lines of their own. The iPhone-only `importMarkdownFile`
hook is gone. `-BitShow pastemd`: `subpage true, props [Tags, booked, budget, leaves, link, related, status], link in text true`.

**Heading links (M7-1).** Typing `[[Trip plan#d` lists Day 1, Day 2, Day 3 with the page under each; `[[#` lists this page's
headings, read from the live text (`textView.headings`, only while the query has a `#`). A tap on a heading link (the missing
`case .heading?` in `tapTarget`) goes through `callbacks.openHeading`: a heading of this page gets the caret (`revealHeading`), another
page opens with `EditorViewController.startHeading`, which puts the caret at the heading's start, scrolled near the top; a heading
the page doesn't have opens it at the top. Journal days and a collection's text get the same through `PageHost.wire`.
[Completion](screenshots/iphone-headingcomplete-light.png) ([dark](screenshots/iphone-headingcomplete-dark.png)),
[opened at Day 2](screenshots/iphone-headinglink-light.png) ([dark](screenshots/iphone-headinglink-dark.png)).

**Link previews (M7-2).** A `UIContextMenuInteraction` on the text view answers only over a link's glyphs (elsewhere it returns
nil and the text's own long press, the loupe and selection, runs as before); the lifted highlight is the link's text lines
(`UIPreviewParameters(textLineRects:)`). The preview is `PagePreviewController` showing the model's `PageStart` (16 lines, from
the heading for a heading link) in a read-only `BitTextView`; actions Open and Copy Link; tapping the preview opens the link as
a tap does (commit style pop). Previews now fit short pages (up to the usual 420 pt), which also helps every page preview in the
Library, collections and search. [Preview at Day 2](screenshots/iphone-linkpreview-light.png) ([dark](screenshots/iphone-linkpreview-dark.png)).

**Image width and caption (M7-3).** A tap on an image selects it (the plan's "a tap on it selects it"): a 2.5 pt accent outline,
the edit menu (Open, Add Caption or Edit Caption, Reset Size when a width is set), and on a single image a 14 pt knob in a 44 pt
target at its lower-right corner. Dragging the knob outlines the new size live and snaps with the model's `ImageWidth.snap`
(25/50/75/100 % of the column and the image's own width), a light impact on each snap; on release the width is written
(`ImageWidth.stored`, nil at its own width) as one undo step ("Resize Image"), the image stays selected and the menu returns.
Double tap on the knob or Reset Size takes the width off. A tap on the selected image opens Quick Look; a tap elsewhere, an
edit or scrolling it away lets go. Galleries take a caption and Open, not a width (the model's rule). Captions are the model's
(the line's own text, small, secondary, centered under the image or gallery).
[Selected](screenshots/iphone-imageselected-light.png) ([dark](screenshots/iphone-imageselected-dark.png)),
[captions and a 240 pt image](screenshots/iphone-captions-light.png) ([dark](screenshots/iphone-captions-dark.png)).

**Gallery reorder (M7-4).** A `UIDragInteraction` lifts an image (the model's `imageHit`; the lift preview is the image's rounded
rect; the session stays in the app). The text view's own drop interaction gets a `UITextDropDelegate` that handles only this
local drag: `dropPerformer = .delegate`, the model's `imageDropTarget(at:moving:)` for where it goes, an accent bar (vertical
between gallery cells, horizontal between lines), and the move on drop; every other drop is UIKit's `suggestedProposal`. The
move is two small edits through UIKit's `replace` (insert the line at the target, delete it at the source) in one undo group,
"Move Image"; the galleries restyle after the move and after its undo and redo. Both interactions are installed once the text
view is on screen, after the first frame (see benchmarks). `-BitShow gallerymove`: `2 after 4: [1, 3, 4, 2, 5 …]`,
`5 before 3: [1, 5, 3, 4, 2 …]`, `Undo Move Image`, two undos back to `[1, 2, 3, 4, 5 …]`, galleries drawn `[1, 3, 1, 3]`.
[Drop bar](screenshots/iphone-gallerydrop-light.png) ([dark](screenshots/iphone-gallerydrop-dark.png)).

**Revision diff (M7-6).** ⋯ ▸ Revert To ▸ a version opens a sheet (medium and large, grabber): the version's date as the title
and why it was kept as the subtitle, Cancel leading, Restore trailing (prominent). The body is a read-only text view of
`ParagraphDiff.runs(from: current, to: version)` (what Restore does, as on the Mac, M7-a6): lines it takes out struck through in
red, lines it brings back in green, the model's `folded` runs as "12 unchanged lines", which open on a tap. Link ids and image
hashes are left out of the shown lines (`[[Title]]`, `![name]`). No changes: the stock empty state. Restore goes through the
existing `PageSession.revert` (M2-9). [Sheet](screenshots/iphone-revisiondiff-light.png) ([dark](screenshots/iphone-revisiondiff-dark.png)).

## iOS polish (M7-8)

Toured Library, a page, the page and Library menus, the Aa sheet, the collection screen, Journal, Tasks, search, a saved search,
Move, the Trash and the new M7 surfaces against the HIG and research/design-pass/native.md. Most of the list from the design pass
was already in; what was small and clearly better:

| # | Before | After | Screenshots |
|---|---|---|---|
| 1 | Library ⋯ was one run of six (Open to, Settings, Daily Template, Trash, Import, Export) | Three sections: places (Daily Template, Trash), files (Import Markdown…, Export All as Markdown), the app (Open to ▸, Settings) | [before](screenshots/iphone-librarymenu-light-before.png), [after](screenshots/iphone-librarymenu-light-after.png) (dark: `-dark-before/after`) |
| 2 | Add Property, alone without an icon in the page ⋯ and the collection ⋯, sat out of line | It has one (`plus.rectangle.on.rectangle`) | [before](screenshots/iphone-pagemenu-light-before.png), [after](screenshots/iphone-pagemenu-light-after.png) |
| 3 | Aa while typing: the keyboard stayed up over the undimmed sheet and hid it | The keyboard goes away first (only for the live sheets, Aa on pages and collections) | [before](screenshots/iphone-aa-light-before.png), [after](screenshots/iphone-aa-light-after.png) |
| 4 | Empty Trash was a footer line; rows had swipes only; Delete erased a page for good without a word | Stock empty state (trash symbol, "Trash Is Empty", the 30-day rule); a row menu (Restore, Delete Now); deleting for good asks first ("Delete “…” Now? You can’t undo this.") | [before](screenshots/iphone-trash-light-before.png), [after](screenshots/iphone-trash-light-after.png) |
| 5 | Page previews were a fixed 360 × 420 card, mostly blank for a short page | They fit the page, up to 420 pt | [link preview](screenshots/iphone-linkpreview-light.png) |
| 6 | Revert To restored the moment a version was picked | A sheet shows what changes, Cancel or Restore (M7-6) | [sheet](screenshots/iphone-revisiondiff-light.png) |

Haptics: one new, a light impact per width snap (the only physical "detent" in M7). Keyboard shortcuts: none to add (the Mac's M7
commands, Split View and image sizes, have no iPhone counterpart; heading completion is the `[[` strip, which already takes the
arrow keys, Return and Esc). Nothing animates on typing or keyboard actions; the only motion added is the system's (context menu,
drag lift, sheet).

## Benchmarks

Release, iPhone 17 Simulator, the M7 base build (`m7` 89dad6a plus only the "Photos" seed hook, as the M6 agent did) and
`m7-b` alternated on the same stores, three rounds, holding the `bench` lock (the agent-device runner closed). The Simulator's display
link runs at 120 Hz in `pagescroll`/step work (8.33 ms budget) and 60 Hz in the journal sweep. Raw JSON:
bench-iphone/ (removed in the repo cleanup; in git history) (`base-*`, `m7b-*`; `m7b-editoropen-1…3` is the build before the change below, `4…6` after).

**"Photos"**, the `pagescroll` page: 12 sections, each a single image (every third at 240 pt) with a caption and a captioned
gallery of three, 48 images, 24 captions.

| | M7 base | m7-b |
|---|---|---|
| `pagescroll` frames: p50 / p95 / p99 / max | 7.4–7.8 / 16.0–16.7 / 20.2–20.5 / 26–30 ms | 7.2–7.4 / 15.5–16.5 / 19.1–21.1 / 24–27 ms |
| `pagescroll` dropped | 13.3–14.0 % | 11.7–13.4 % |
| Page height | 6,761 pt (captions as body text) | 6,606 pt (captions small) |
| `editoropen` of Photos, first editor of the process: viewDidLoad / first frame | 76–92 / 277–320 ms | 71–95 / 264–302 ms |
| `editoropen`, second editor: first frame | 55–97 ms | 86–88 ms |

The first round showed the first editor's `viewDidLoad` 10–30 ms slower (95–102 ms vs 62–91): making the link menu and the drag
interactions in the text view's init. They are now installed when the view reaches a window, after the first frame; the second
round above has no difference beyond noise. Scrolling the image page is as before (same frame numbers within noise, the dropped
share is the Simulator's image decoding on both builds).

**Journal**, 366 days (`-BitSeedJournal 366 -BitBench journal`):

| | M7 base | m7-b |
|---|---|---|
| First layout / first frame | 114–130 / 174–178 ms | 117–134 / 177–185 ms |
| Step work p50 / p99, steps over 8.3 ms (of ~6,200) | 0.16 / 5.80–5.91 ms, 0–1 | 0.16 / 5.85–5.96 ms, 0–2 |
| Display-link sweep, dropped (of ~3,740) | 52–63 | 61–66 |

Within run-to-run noise; the journal's text views add nothing per keystroke or per scroll step (the interactions are made once
per text view, after it is on screen).

## Proposed decisions (beyond the plan)

1. **A tap on an image selects it; a tap on the selected image opens it.** (Changes M5-27's "a tap opens Quick Look": now it takes
   two taps, like Pages and Freeform.) Selection shows the outline, the edit menu and, on a single image, the handle.
2. **The iPhone image menu is the edit menu** (Open, Add Caption / Edit Caption, Reset Size) shown on selection; no size names
   (the Mac's Size ▸ submenu, M7-a9), since the handle is right there.
3. **Touch and hold on an image lifts it** (the drag), on a link shows the preview menu; the two never share a target.
4. **Copy Link in a link's menu copies the link itself** (`[[Title › Heading|p:id#Heading]]`; in-page links keep their short
   form), so it pastes as the same link in another page; the page menu's Copy Link still copies the share URL.
5. **Opening a heading link brings up the keyboard** (the plan's caret at the heading start needs first responder on iPhone). If
   that's too eager on the phone, the alternative is to scroll to the heading without focusing (one line in `revealHeading`'s
   iOS branch).
6. **The revision diff's folds open on a tap** (iPhone); direction as on the Mac (current → version, M7-a6).
7. **Deleting from the Trash asks first** (swipe and menu); moving to the Trash still never asks (M5-24).
8. **The link menu and image drag are installed after the text view is on screen** (performance).

## Changes to shared code

- `Packages/BitTextKit/Sources/BitTextKit/BitTextView+iOS.swift` (iPhone-only): the paste delegate on
  `callbacks.importMarkdownFiles` (removed `importMarkdownFile`); `tapTarget` handles `.heading`; `linkMenu` and its context
  menu interaction; image selection, the resize handle and the image edit menu; the image drag with the text drop delegate;
  `moveLine` (two UIKit edits) and `restyleGalleries`; `@_spi(Checks)` hooks (`checkImageDrop`, `showImageDrop`, `drawnGalleries`).
- Nothing else shared changed: no BitKit, `Apps/Shared`, `BitTextView+Shared`, `BitTextView+Images`, `EditorEngine` or
  `BitLayoutFragment` edits. The model's API fit, with one exception below.
- **Not used on iPhone: `BitTextView.moveImage` and `setImageWidth`** (`BitTextView+Images.swift`). Both go through `replaceBlock`,
  which edits the text storage directly; on iPhone that makes UIKit's text undo manager (`_UITextUndoManager`) drop every step
  before it (measured with `-BitShow gallerymove`: after two `replaceBlock` moves, one undo, then `canUndo false`). The iPhone
  uses `EditCommands.setImageWidth` through UIKit's `replace` and its own two-edit move instead. The lead may want `moveImage` and
  `setImageWidth` routed the same way on iOS (an `#if os(iOS)` in `BitTextView+Images`) so nothing calls the lossy path.

## Risks

- **`replaceBlock` loses earlier text undo on iPhone** (older than M7): table edits, Delete Table, Change View and Remove
  Collection View in a page each keep only their own step and drop what was typed before. M3-10 chose the direct edit to dodge
  smart dashes in `---`; the fix is a UIKit `replace` for edits without dashes, or re-registering the dropped steps. Worth a
  follow-up.
- **Real drags weren't driven**: agent-device drags only between accessibility elements, and gallery cells are drawn. The move,
  the drop target and the bar are checked by `-BitShow gallerymove` / `gallerydrop`, which call the same code the drop calls.
  The knob drag was driven (`gesture pan`): it resized and wrote `|197`, Reset Size took it off.
- **Galleries restyle a turn after an undo or redo of a move** (an async restyle registered in the undo group), so for one frame
  the old gallery may show.
- **The page-link property sheet** filters `[[` results to pages, so a query with `#` (now heading search, M7-a5) finds nothing
  there.
- **The Simulator display link** and its image decoding make `pagescroll` drop 12–14 % of frames on both builds; the phone at
  120 Hz will differ. Check on the phone next time it's connected.
- **First launch on a fresh store**: `-BitShow pastemd` once logged `subpage false` because seeding took longer than its 1.5 s
  wait; it passes on the next launch (the check's timing, not the import).
