# M3 results (M2 follow-ups, Korean writing, tables, slash commands, print, math, images), 2026-11-29

Machine: macOS 27.3, Xcode 27.3 beta 2, Swift 6.4.4, typst 0.15.1, wrangler 4.169.0. iPhone 17 Simulator (iOS 27.3) and your iPhone 17.
Branch `m3` (from `m2`). Decisions M3-1…M3-19 are in PLAN §15d; the M4 plan is PLAN §19.
Screenshots: [screenshots/](screenshots/). Print previews: [print/](print/).

## How to rerun

```sh
xcodegen && Packages/TypstKit/build-xcframework.sh      # once (the Rust build changed: rerun it)
cd Packages/BitKit && swift test                        # 25 tests
# Print: every template on the sample pages (PDF + .typ next to them)
bit.app/Contents/MacOS/bit -BitDatabase /tmp/x.sqlite -BitBackground YES -BitExportPDF /tmp/out/run.pdf -BitTemplate all
# Checks that don't take focus (-BitBackground YES): -BitShow spelling | tabletest | images -BitImages <dir> | print | export
tools/bench-typing.sh 5                                 # runs in the background now
```

`-BitBackground YES` launches without activating, so checks don't steal focus. The insertion-caret check (`-BitShow emptycaret`) needs a key window: run it with `open -n` while nobody types.

## Part 1: M2 follow-ups

| Item | Result |
|---|---|
| iPhone Library drag | The crash log on your phone (13:55:43) predates the fix (13:56:58) and shows the old path (`didReorder → applySnapshot` inside the reorder). No crash since. **Waiting for your confirmation on the device.** |
| iPhone search close hitch | Unchanged since M2-29; **waiting for your confirmation**, then Instruments if it persists |
| Mac caret on empty lines | M2-30 never worked: AppKit resets the insertion indicator's frame on every caret update. A frame watcher made it hold (14 → 24 pt in the log), but per your note ("kill the fake text caret") the resizing is **removed**: the Mac shows AppKit's own caret (M3-5). iPhone keeps its `caretRect(for:)` version |
| Page under a parent deleted elsewhere | Re-homed at the top level as a normal op (M3-4); test `pageUnderADeletedParentIsRehomed` fails without the fix |

## Korean writing (M3-1…M3-3)

- **Spelling additions:**
  - What's checked: 국립국어원's frequent misspellings (몇일, 금새, 왠만, 되요/되서/되야, 않돼/않했, -ㄹ께, 함으로서, 읍니다…) and dependent-noun spacing (할 수 있다, 것, 거, 데, 만큼, 뿐, 줄, 수밖에).
  - What's left alone: correct text that looks similar, by exception lists. Examples: 선생님들께, 할수록, 날것, 마을만큼, 하늘만큼, 길거리, 제작년도, 몇 일본인, 칼을 갈려고, 갔는데, 너뿐. Your 36 KB report: 0 flags.
  - Mac: marks look exactly like system spelling. The fixes, Ignore and Learn replace the system's own section of the context menu. Cost: 0.05–0.09 ms per line, only when the system checker looks at a changed paragraph.
  - iPhone: checked when typing pauses (changed lines only). Drawn as the system's red dots, only while editing. A tap opens the fixes / Ignore / Learn Spelling.
  - [mac](screenshots/mac-korean-spelling.png) · [iphone](screenshots/iphone-korean-spelling-menu.png)
- **Search:**
  - `할수있다` finds `할 수 있다`, and `ㄷㅋ` finds 도쿄 in page bodies.
  - How: a shadow table (text without spaces, and its 초성) with its own trigram index, backfilled by migration. The original index stays.
  - Snippets match the same way.
- **원고지 매수** in Aa on Korean pages: "N manuscript sheets of 200 characters", counted by rows of 20 squares, with paragraph indents. [mac](screenshots/mac-aa-manuscript.png)

## M3 features

**Slash commands (M3-6).**
- `/table /task /heading /subheading /bullet /numbered /quote /callout /code /math /inline-math /date /link /divider /image`, with Korean aliases (표, 할일, 수식…).
- They use the existing completion UI. `/` opens only at a line start or after a space, so "and/or" and URLs don't trigger it.
- [mac](screenshots/mac-slash-commands.png)

**Tables (M3-7…M3-10).**
- The spike: `NSTextTable` falls back to TextKit 1 on macOS and on iOS 27 as soon as it's drawn ([mac](screenshots/spike-nstexttable-mac.png), [iphone](screenshots/spike-nstexttable-iphone.png)). So D8 stands.
- **Mac:** a stock `NSTableView` over the table's reserved space.
  - Look: booktabs rules, semibold header.
  - Editing: click a cell to edit (raw markdown while editing); Tab/Return move between cells; Tab past the end adds a row. ⌘↩ / ⇧⌘↩ add a row below or above; ⌥⌘→ / ⌥⌘← add a column. Double-click a header to rename it.
  - Header-click sort (`sort=`, display only); column resize (`widths=`); hover + buttons; a context menu (insert/delete, align, sort, Copy as Markdown, Delete Table).
  - [table](screenshots/mac-table.png) · [sorted, editing](screenshots/mac-table-sorted-editing.png)
- **iPhone:** the same look as a grid. It runs edge to edge and scrolls sideways when wide, like Notes.
  - A tap opens a stock edit sheet (columns with align menus, a section per row, swipe to delete or insert); a long press gives quick actions.
  - [grid](screenshots/iphone-table-grid.png) · [sheet](screenshots/iphone-table-sheet.png)
- **Both:** every change is one undoable text edit, and a cell edit changes one line.
- **Pipes never show** (your call). The self-test drives the real paths: edit+Tab, undo, sort, insert row, Tab past the end, ⌘↩, ⌥⌘→, and the caret skipping the table.
- **Bug found and fixed:** on iPhone, UIKit's `replace(_:withText:)` on a view that isn't first responder turned `---` into em dashes, so edits from the sheet now write the text storage directly (M3-10).

**Math (M3-15).**
- `$…$` and `$$` blocks; prices stay text.
- On screen, the embedded Typst renders each formula with the print math font, cached and drawn in the text colour. The source shows at the caret.
- [mac](screenshots/mac-math.png) · [iphone](screenshots/iphone-math.png)

**Images and files (M3-16).**
- Paste and drop (Mac), paste and the photo picker (iPhone), `/image`.
- Storage: SHA-256 → a local file → uploaded to R2 by the engine. Other devices download on first view.
- Display: one image at its aspect; consecutive images as a gallery; PDFs as chips. A click or tap opens Quick Look.
- Print embeds them.
- [mac](screenshots/mac-images-gallery-pdf.png)
- End to end against `wrangler dev`: 5 blobs uploaded, outbox empty.

**Synced revisions (M3-17).** A conflict's losing version is now on every device. The engine test checks it once per device.

**Server (deployed with your OK).** On bit.ij5.dev:
- R2 bucket `bit-blobs`, blob routes (hash checked, 50 MB cap, device token), and hourly blob GC.
- The `revision` entity and the `printTemplate` field.
- `/api/health` lists `features`; unknown fields are now stripped instead of rejecting the op.
- Smoke test: health lists the features; blob and sync routes return 401 without a token; sign-in still goes through Access.

## Print templates (M3-11…M3-14, M3-19)

| | |
|---|---|
| English sample | ![](print/templates-en.png) |
| Korean sample | ![](print/templates-ko.png) |
| Before / after (the same page) | ![](print/before-after-sample.png) |

Note: the two sheets above were rendered before Notebook was removed and Minimal and Essay were merged into Simple. In them, "Minimal" = Simple · Pretendard and "Essay" = Simple · New York.

- **Templates:**
  - **Simple:** Font is Pretendard or New York, and each font has its own tuned design underneath.
  - **Report:** your AMS template.
  - **Speech:** your speech.typ, script and notecards.
  - **Letter:** with the Font setting.
  - **Handout:** with the Font setting.
- **Every template handles** headings, lists, tasks (drawn checkboxes), quotes and callouts (localized labels on Korean pages), code, tables (booktabs, lining tabular figures), math, images, footnotes, links and highlights.
- **Korean details:** Hangul is scaled per pairing (0.85× medium against Computer Modern, 0.93× against New York) and uses lining figures; there's no hyphenation for Korean; emphasized Hangul is set in gothic.
- **UI:**
  - Mac: ⌘P / ⇧⌘P open an AppKit sheet with a live preview ([sheet](screenshots/mac-print-sheet.png)).
  - iPhone: ⋯ ▸ Print or Export… opens a picker, then the share sheet ([picker](screenshots/iphone-print-picker.png)).
  - The choice is saved on the page and synced.
- **Speed:** 7–28 ms per compile once fonts are parsed (212 ms the first time, then cached for the process).

**Fonts and size:**

| | M2 | M3 |
|---|---|---|
| Mac app | 70 MB (binary 61 MB) | **55 MB** (binary 28 MB) |
| iPhone app | 70 MB | **55 MB** (binary 28 MB) |
| Static Typst library per slice | 94 MB | 43 MB |

The size fell even though 27 MB of print fonts are now bundled (full list: `Packages/BitTextKit/Sources/BitTextKit/Resources/Fonts/README.md`):
- Pretendard ×4: 5.6 MB, subset;
- Noto Serif KR Medium/Bold: 8.4 MB, subset (no Hanja);
- New Computer Modern ×4 + Math: 4.0 MB;
- DejaVu Sans Mono ×2: 0.7 MB;
- Nanum Myeongjo ×3: 9.3 MB (already there).

What paid for it:
- typst-assets' embedded fonts came out of the binary (−9.6 MB);
- fat LTO with one codegen unit;
- Release builds stripped (−17 MB; dSYMs kept).

New York, SF and Apple SD Gothic Neo still come from the system.

## Benchmarks (Mac, Release)

| | M2 | **M3** |
|---|---|---|
| Typing p50, Latin / Korean / structural (alternating A/B, same busy machine, 4 rounds each) | 4.0 / 3.5 / 4.4 ms | **4.0 / 3.5 / 4.4 ms** |
| Same on a quiet machine (M2's own run) | 2.7–2.8 / 2.3–2.5 | not re-measured quiet (this machine is busy) |
| Height changes while scrolling | 0 | **0** |
| Scroll frame work p99 (full layout) | – | **1.6 ms**, 0 dropped of 1,033 |
| TextKit 1 fallbacks | 0 | **0** |

During M3 one change made typing twice as slow (7.9 ms). It was checking for inline math in `renderingSurfaceBounds`, which runs far more often than drawing. The A/B caught it and it's reverted. The absolute typing numbers above read ~1.2 ms high only because the machine was busy for both builds (the Simulator plus your running bit). A quiet-machine rerun is still to do.

## Risks

- **Formula rendering is asynchronous.** A page full of new formulas shows estimated widths for a moment, then settles (one restyle per formula).
- **Images are decoded at 2400 px on the long side.** Many large photos on one page cost memory (the cache holds 300).
- **The Mac's legacy keychain** on ad-hoc builds may still ask once after a rebuild (M2 risk, unchanged).
- **iPhone 7-day profile:** the build installed today expires in a week.
- **Hanja** in Report/Speech falls back to Nanum Myeongjo (Noto Serif KR is subset without Hanja).

## Design changes and why

- Tables never show their pipes (your call). The caret skips them.
- One Simple template with a Font setting instead of Minimal + Essay (your call). Notebook removed (your call).
- Korean print breaks between syllables, book style (your note: boxing words looked weird).
- Math is rendered with Typst instead of SwiftMath: one renderer, one font, for screen and paper.
- Export as PDF stays on ⇧⌘P; Print takes ⌘P (the standard).

## Not done yet

- Your device checks of the Library drag fix and the search close (and Instruments if needed).
- A quiet-machine typing benchmark.
- iPhone: images were checked through the shared code and the Mac. The photo picker and paste weren't driven in the Simulator (agent-device can't paste images).
