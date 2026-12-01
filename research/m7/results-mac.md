# M7 results, Mac and model (m7-a), 2026-11-30

Machine: macOS 27.3, Xcode 27.3 beta 2. Branch `m7-a` from `m7` (89dad6a). The lead's plan: [plan.md](../archive/plans/m7-plan.md).

Commits:
- `c9708dc` **BitKit: M7 model** (heading links, page start, image width and captions, gallery moves, revision diff): the
  commit the iPhone agent merges.
- `db33e91` **BitKit: M7 model, share previews** (favicon, touch icon, title card; Worker assets and the `icons` feature).
- `b972780` Mac M7 UI (split view, heading links, link previews, image width and captions, gallery moves, revision diff).
- `31a896f` Mac bench `imagescroll`; a decode restyles only the image lines.
- this file.

## Tally

| Item | State | What landed |
|---|---|---|
| **M7-1 Heading links** | done (Open Quickly part skipped) | Model: `[[Title › Heading\|p:id#Heading]]`, `PageLink.markdown(id:title:heading:)` (title nil = same page, label "Heading"), `PageLink.target(_:)`, `PageHeadings` (list, fuzzy `matching`, first-match NFC/any-case `find`/`location`, GitHub-style `slug`/`slugs`); the link index and backlinks ignore the anchor. Share pages: `<h2 id="slug">`, heading links go to `#slug` (this page, `Options.pageId`) or `<share url>#slug`; export writes `[Title › Heading](Title.md#heading)`; Typst keeps the label. Completion (Apps/Shared): `[[Page#q` lists that page's headings, `[[#q` this page's (live text via `currentHeadings:`), no Create row. Mac: the `[[` panel lists them ([light](screenshots/mac-headingcompletion-light.png), [dark](screenshots/mac-headingcompletion-dark.png)); a heading link opens its page with the caret at the heading's start, scrolled near the top ([after opening Packing list › Shoes](screenshots/mac-headinglink-light.png)); a missing heading opens the top. Open Quickly doesn't search headings (skipped: it fits poorly in a page list; `[[#` covers the need). |
| **M7-2 Link previews** | done | `PageStart` (title, properties line, first 12 lines as markdown, an image counting four, tables and `bit-view` blocks left out, from the heading for a heading link). Mac: 0.5 s hover on a page link shows a transient `NSPopover` with a read-only `BitTextView` (the editor's styler at 13 pt); it closes when the pointer leaves the link (and the popover); clicks still open. [light](screenshots/mac-linkpreview-light.png), [dark](screenshots/mac-linkpreview-dark.png) |
| **M7-3 Image width and caption** | done (Return-offers-caption skipped) | Parser: `![name\|320](…)` / `\|320x200` → `LineStyle.imageWidth`, the run is the name only; a wholly emphasized line right after image lines → `LineStyle.isCaption` (bold inside allowed; the block stays `.paragraph`, new `BlockState.image`). Editor (shared): a single image draws at its width (capped at the column, aspect kept, no height cap since the width was chosen); the caption is the line's own text, small (0.8 × body), secondary, centered under the image (tail indent to the image's right edge), editable in place; galleries take one caption, centered under the gallery. Edit commands: `setImageWidth`, `addCaption` (inserts `*Caption*` with the word selected, or selects an existing caption), `ImageWidth.snap/stored` (25/50/75/100 % and the own width). Mac: a corner handle on hover; drag shows an outline and the percentage, snaps, one undoable edit; double-click resets ([resize](screenshots/mac-imageresize-light.png)); right-click: Quick Look, Add/Edit Caption, Size ▸ Small/Medium/Large/Full Width/Actual Size (checked) ([page](screenshots/mac-figures-light.png), [dark](screenshots/mac-figures-dark.png)). HTML `<figure>`, `<img width=>`, `<figcaption>` (a gallery's in `<figure class="captioned">`); Typst `bit-image(…, width: 47%, caption: […])`, `bit-gallery(…, caption: […])`. |
| **M7-4 Gallery reorder** | done | `EditCommands.moveLine(from:to:)`: one edit over the lines between, the moved line selected. Mac: drag an image (a pan that only looks at presses on images, so other clicks reach the text at once): the image lifts, a drop indicator shows between gallery cells (vertical) or between lines (horizontal); dropping moves the line inside the gallery, into another, or out between lines; one undo step "Move Image". [drag](screenshots/mac-imagedrag-light.png) |
| **M7-5 Split view** | done | View ▸ Split View (retitled Close Split View), File ▸ / sidebar menu Open in Split View, ⌥-click a link, a sidebar row, a Tasks or search row. Two `ContentPane`s (content, history, Aa) in a stock `NSSplitView`, thin vertical divider, 360 pt least pane; the focused pane follows the first responder and drives the title, toolbar, Back/Forward and sidebar selection; Close keeps the focused page; restoration keeps both places and the focus (`splitPage`, `activePane`). [light](screenshots/mac-split-light.png), [dark](screenshots/mac-split-dark.png) |
| **M7-6 Revision diff** | done | `ParagraphDiff.runs(from:to:)` on the merge's own `ParagraphMerge.lineChanges` (Myers line diff, factored out, not a second LCS) and `folded(_:context:minimum:)`. Mac: Revert To ▸ version opens a sheet: what reverting does (current → version): lines it takes out struck through in red, lines it brings back in green, unchanged runs folded ("11 unchanged lines"), a one-line summary; Cancel / Revert; Revert goes through `PageSession.revert` (M2-9, "Before reverting" kept). Link ids and blob hashes are left out of the shown lines. [light](screenshots/mac-revisiondiff-light.png), [dark](screenshots/mac-revisiondiff-dark.png) |
| **M7-7 Share previews** | done; **needs a Worker deploy** | `Server/public/` favicon.svg (the brand's), favicon.ico (32 px PNG in an ICO), apple-touch-icon.png (180 px, from `iOS-Default-1024.png`), served as Workers static assets (`assets` in wrangler.jsonc, `_headers` for a day's cache); `/api/health` adds the `icons` feature, and share HTML links the icons only when the server has it (an M6 server keeps working). A page without an image gets an `og:image` card, 1200 × 630, paper, the title in the system font, the wordmark lower left ([card](screenshots/share-card.png)), drawn on the device (`ShareCard`, Core Graphics, both apps), stored as a blob (`Store.addBlobNow`, synchronous so the upload right after finds it) and copied into the share like its images. Checked end to end on `wrangler dev` with a Mac scratch store: icons 200 with types, the share page has the links and the card URL, the card PNG served. |
| **M7-8 UX pass, M6 follow-up** | done (Mac) | Tags pills: token fields and value cells clip to their column (views don't clip by default since macOS 14). The new surfaces use stock controls (NSPopover, sheet with Cancel/Revert and the default button, NSSplitView, NSMenu), standard sizes, no animation on typing; the image menu offers sizes by name, not only by drag. |

## Tests (BitKit, 67, all pass; 4 new in `M7Tests` plus the `figures` golden)

- `headingLinksParseAndResolve`: label/target writing, the index links the page not `#heading`, NFC + any case, first match, a
  missing heading resolves to nil, slugs.
- `imageWidthAndCaption`: `|320`, `|320x200`, a non-numeric `|wide` stays in the name, the caption rule (wholly emphasized,
  directly after image lines), and editing the image line away re-reads the caption line.
- `galleryMoveIsOneEdit`: down, up, out of the gallery, a no-op move, plus `setImageWidth` and `addCaption` on an existing caption.
- `revisionDiffRuns`: removed before added at a change, folding with context.
- Goldens: a new `figures` fixture (heading links to this page, a shared page and an unshared one; an image at 320 with a caption
  holding bold; a captioned gallery; a partial-emphasis line that is not a caption; a Korean heading) in Typst and HTML; every HTML
  golden changed for heading ids (and the rich ones for icon links). Each test uses API that didn't exist before its change, and
  the index assertion fails on the old `payload.dropFirst(2)` target.

## Benchmarks (Mac, Release)

| | M6 | **M7** |
|---|---|---|
| Typing p50, Latin / Korean / structural (3 runs, interleaved with the M7 base build) | 2.8–2.9 / 2.3–2.4 / 3.0–3.2 (base today: 2.8 / 2.2–2.3 / 2.9–3.1) | **2.6–2.8 / 2.2–2.4 / 2.8–3.2** |
| Long note scroll: p99, dropped, height changes | 1.15 ms, 0 of 1,032, 0 | **1.09 ms, 0 of 1,032, 0** |
| Image page (new `-BitBench imagescroll`: 30 sections, an image at a width + caption and a captioned gallery each) | — | warm: p99 0.9–1.1 ms, **0 dropped** of 499, 2 height changes (≤ 9 pt); first sweep: p99 1.2–1.8 ms, 0 dropped, 31 changes |

Typing: the machine was loaded (another agent's build and the Simulator app, load 7–9, my bench lock held), so I ran my
build and the M7 base build (89dad6a, the main checkout's Release build) alternately, three runs each: no difference beyond
noise. Single runs of mine alone under the same load ranged 2.6–3.5 / 2.3–3.0 / 3.0–4.0.

The image page's height changes are older than M7: without captions the same page has 30 / 2 (`-BitBenchNoCaptions YES`). A
decoded thumbnail arriving restyles its run's lines, which makes TextKit lay them out again from an estimate. I kept captions out
of that restyle (it took the first sweep from 58 to 31 changes and the largest jump from 27 to 9 pt). A real fix (redraw without
restyle when only the pixels arrived) is a proposed follow-up.

## Proposed decisions (beyond the plan)

- **M7-a1 The caption is text, not a drawing.** The caption line stays the line's own text, styled small, secondary and centered
  under its image (tail indent to the image's edge), so it is edited in place with IME, undo and spelling like any text; the
  fragment doesn't draw it. A gallery caption centers under the whole gallery.
- **M7-a2 Print no longer prints an image's file name as its caption.** Only the caption line prints (`figure(numbering: none)`),
  as on screen and on share pages (M0-1: print follows the editor). Before M7, Typst printed the alt (usually "IMG_1234.jpg").
- **M7-a3 A chosen width lifts the height cap.** An image without a width keeps M3's rule (own size, at most 26 lines tall); with
  a width it is that wide (capped at the column) at its own aspect, however tall.
- **M7-a4 Heading text in a link is the heading as shown** (markers dropped, `|` → `-`, `]]` → `] ]`, NFC), compared without case;
  anchors are GitHub slugs of that text, the first heading keeping the plain slug, so `#slug` lands on the heading a link names.
- **M7-a5 `[[Page#`** splits at the last `#`; the page part is an exact title (any case) else the best fuzzy match. A page whose
  title contains `#` therefore can't be searched by that part in `[[` (rare; the iPhone's page-link property sheet goes through the
  same `items`, so typing `#` there shows headings instead of pages).
- **M7-a6 Revision diff direction.** The sheet shows what Revert would do to the page now (current → version): red lines go away,
  green ones come back; the summary line says so in words.
- **M7-a7 Split view opens with the same place in the new pane** (View ▸ Split View); Open in Split View / ⌥-click put the target
  there; the new pane takes the focus. No visual marker for the focused pane beyond the caret, the title and the sidebar (Xcode's way).
- **M7-a8 The og card is a blob** (`Link Preview.png`, one per title, deterministic bytes), synced like attachments; it's tiny,
  and the server's blob GC treats it like an unreferenced blob (the share keeps its copy).
- **M7-a9 Image sizes by name** in the image menu (Small 25 %, Medium 50 %, Large 75 %, Full Width, Actual Size): the keyboard-
  and trackpad-free way to the same snaps.

## For the lead

- **Public API after the model commit** (small, additive): `ShareSync.Renderer` gained a third parameter (the server's features)
  in `db33e91`; `Store.addBlobNow`; `HTMLRenderer.Options.icons`; `BitTextView.onHoverLink`/`HoveredLink` (Mac only);
  `@_spi(Checks)` screenshot hooks. Nothing the iPhone uses changed shape after `c9708dc`.
- **iPhone needs** one line in `BitTextView+iOS.tapTarget`: `case .heading?` (today heading links fall into `default` and don't
  open on a tap), and `openHeading` wired like the Mac's.
- **Deploy**: the Worker (static assets + `icons` feature) for favicons and the touch icon. Until then share pages render without
  icon links and with the card (cards need no deploy).
- **The owner's real bit.app was running** during this work. `tools/shot.sh` picks bit windows by app name and would have caught
  its windows; I captured with a private copy filtered to my process id (`build/m7/shotpid`). Worth changing `tools/shot.sh` to take
  a PID.
- Not verifiable without HID: ⌥-click (it reads `NSApp.currentEvent`'s modifiers), the hover delay, real drags of the handle and of
  images. Screenshots use the same code paths entered from launch hooks.

## Risks

- Image pages restyle on decode arrival (older than M7, above).
- The image pan holds back the mouse-down only for presses on an image (`shouldAttemptToRecognizeWith`); a press that starts on an
  image and doesn't move becomes the stock click (Quick Look) after the recognizer fails.
- Two panes on the same page are two `PageSession`s, which is how two windows on one page already work.
