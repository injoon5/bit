# M7 results (Editor and links), 2026-11-30

Machine: macOS 27.3, Xcode 27.3 beta 2, iPhone 17 Simulator (iOS 27.3).
Branch `m7` (from `m6`): 18 commits plus merges, from `m7-a` (BitKit model, share pages, Mac UI; Opus) and `m7-b` (iPhone UI and
polish; Opus). The plan: [plan.md](../archive/plans/m7-plan.md). Per-platform reports: [results-mac.md](results-mac.md), [results-iphone.md](results-iphone.md).
Decisions M7-1…M7-20 are in PLAN §15h. Screenshots: [screenshots/](screenshots/) (Mac ones partly real window captures now that
Screen Time no longer shields bit).

## How to rerun

```sh
xcodegen && (cd Packages/BitKit && swift test)          # 67 tests (4 new, goldens updated)
bit -BitDatabase /tmp/x.sqlite -BitSeed YES -BitBench imagescroll -BitQuitAfterBench YES    # a page of images, widths, captions
```
The M7 `-BitShow` hooks (split, linkpreview, revisiondiff, imageresize, gallerydrop…) are listed in [tools/README.md](../../tools/README.md).

## Features

| Item | Mac | iPhone |
|---|---|---|
| **Heading links** (4-2, M7-1) | `[[Page#` and `[[#` complete headings; the link reads "Page › Heading"; opening puts the caret at the heading. [completion](screenshots/mac-headingcompletion-light.png), [link](screenshots/mac-headinglink-light.png) | Same in the suggestion strip; a tap opens at the heading. [completion](screenshots/iphone-headingcomplete-light.png) |
| **Link previews** (11-4, M7-2) | Hover 0.5 s: a transient popover with the page's start, styled by the editor. [preview](screenshots/mac-linkpreview-light.png) | Touch and hold: the system preview of the page's start, Open, Copy Link. [preview](screenshots/iphone-linkpreview-light.png) |
| **Image width and caption** (6-4, M7-3) | Corner handle with snaps (25/50/75/100 %, actual size), double-click resets; Size ▸ and Add Caption in the image's menu; captions centered under images and galleries. [figures](screenshots/mac-figures-light.png), [resize](screenshots/mac-imageresize-light.png) | A tap selects the image (outline, handle with a haptic per snap, Open / Add Caption / Reset Size). [selected](screenshots/iphone-imageselected-light.png), [captions](screenshots/iphone-captions-light.png) |
| **Gallery reorder** (6-5, M7-4) | Drag an image with a drop indicator, inside a gallery, to another, or between lines; one undo. [drag](screenshots/mac-imagedrag-light.png) | Touch and hold lifts it; a bar shows the drop place; one undo. [drop](screenshots/iphone-gallerydrop-light.png) |
| **Split view** (11-2, M7-5) | View ▸ Split View, Open in Split View, ⌥-click; two panes with their own history and Aa; the focused one drives title, toolbar and sidebar; restored. [split](screenshots/mac-split-light.png) | (Mac only) |
| **Revision diff** (9-2, M7-6) | Revert To opens a sheet: what reverting does (removed red and struck, added green, unchanged folded), Cancel / Revert. [diff](screenshots/mac-revisiondiff-light.png) | The same in a sheet with Cancel / Restore; folds open on a tap. [diff](screenshots/iphone-revisiondiff-light.png) |
| **Share previews** (10-2, M7-7) | Favicon, touch icon and a title card (`og:image`) when a page has no image, rendered on the device. [card](screenshots/share-card.png). Icons need the Worker deploy | same renderer |
| **UX and polish** (M7-8) | Tags pills clip to their column (M6 follow-up) | `.md` paste/drop through the shared callback; Library ⋯ in sections; Add Property with icons; the Aa sheet hides the keyboard; Trash empty state, row menu, confirm before deleting for good; previews fit short pages. Before/after: `iphone-*-before/after.png` |

## Benchmarks

Mac, Release, after the merge (load ~5–7: your apps and bit running).

| | M6 | **M7** |
|---|---|---|
| Typing p50, Latin / Korean / structural (3 runs) | 2.8–2.9 / 2.3–2.4 / 3.0–3.2 | **2.7–2.9 / 2.2–2.4 / 2.9–3.1** |
| Long note scroll: p99, dropped, height changes | 1.15 ms, 0, 0 | **1.03 ms, 0 of 1,032, 0** |
| 500-row table: open, p50 / p99, dropped | 305 ms, 2.8 / 8.7, 4 | **304 ms, 2.8 / 7.6, 4 of 357** |
| Journal, 366 days: open, scroll p99, dropped | 56 ms, 4.4 ms, 0 | **55 ms, 4.1 ms, 0** |
| Page of images and captions (new): warm scroll p99, dropped | — | ~1 ms, 0 (m7-a) |

The image page's first scroll has ~30 height changes of up to 9 pt, as before M7 (an image restyles when its decoded thumbnail
arrives). Proposed for the optimization audit after M9.

iPhone (Simulator, alternating with the `m7` base build on the same store, m7-b):

| | Base | M7 |
|---|---|---|
| Page of 48 images, 24 captions: step p50 / p99 | 7.4–7.8 / 20.2–20.5 ms | 7.2–7.4 / 19.1–21.1 ms |
| First editor: viewDidLoad / first frame | 76–92 / 277–320 ms | 71–95 / 264–302 ms |
| Journal 366 days: first frame, step p99 | 174–178 ms, 5.8–5.9 ms | 177–185 ms, 5.9–6.0 ms |

## App size

Mac 59 MB, iPhone (Simulator build) 59 MB: unchanged from M6.

## Risks

- **iPhone undo history (older than M7, found now)**: an edit made through the shared `replaceBlock` path (table edits, Delete Table,
  Change View, Remove Collection View) empties UIKit's text undo stack, so what was typed before it can no longer be undone. M7's
  iPhone code avoids it; tables still use it. Fixed in M8's batch.
- **The Worker deploy** for M6 (`pageLinks`, `searches`) and M7 (`icons`) waits for your OK; until then saved searches and page
  links stay on their device, and share pages have no favicon (the title card works without it).
- `tools/shot.sh` matches bit's windows by app name, so it would capture your real bit.app when it runs; the agents used a
  PID-filtered copy. Fixed in M8's batch.
- Real drags (the resize handle on the Mac, gallery drags on both) were checked through launch hooks, not real pointer events.
- Mixed builds, as in M6: update the Mac and your iPhone together.

## Decisions (PLAN §15h)

M7-1…M7-8 as planned; M7-9…M7-20 from the agents and the lead: the caption is the line's own text, styled (not drawn); print
drops file-name captions; a chosen width lifts the height cap; heading text and slugs; `[[Page#` splits at the last `#`; the diff
shows what reverting does; split view opens on the same page; the title card is a blob; image sizes by name on the Mac; iPhone image
selection (tap selects, tap again opens; changes M5-27); a link's Copy Link copies the link; Trash asks before deleting for good;
on iPhone a heading link scrolls to the heading without bringing up the keyboard (lead's call over m7-b's proposal).

## Next

M8, the agent API: a `bit` CLI and MCP server on the Mac, the same tools remotely on the Worker with agent tokens, bulk import
for Obsidian and Notion.
