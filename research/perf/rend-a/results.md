# rend-a: rendering fixes the owner sees (results)

Branch `rend-a` from `perf` (94a8448). Opus, 2026-12-01. Source: Fable's rendering audit (findings 3, 4, 5, 17,
18, 19, 25, and Paper's `effectiveRange` note). All checks ran on scratch stores; the Mac screen was locked the
whole session (`CGSSessionScreenIsLocked = 1`), which matters for item 1 on the Mac.

## What changed

| # | Item | Commit | Where |
|---|---|---|---|
| 0 | Checks: `-BitShow sideways` (both apps), `tools/swipe.swift`, the sidebar's own time in the `vault` bench | 295102a | `Apps/*/LaunchHooks+RendA.swift`, `Apps/Shared/RendASamples.swift` |
| 1 | iPhone sideways scroll lock (finding 3) | a73fcf6 | `SidewaysScroll+iOS.swift`, `BitTextView+iOS.swift`, the table and embed scrollers |
| 2 | iPhone Settings and Aa opaque at the medium height (finding 4) | 279a407 | `Sheets.swift` (`setOpaqueSheetBackground`), `LibraryViewController`, `PageSettingsSheet` |
| 3 | iPhone image viewer: swipe down and pinch close it, lands on the last image (finding 5) | 284cbea | `PageHost.swift` |
| 4a | Borders and fills follow light and dark (finding 18) | c12da81 | completion menu, icon picker, iPhone image outline, PDF template cells |
| 4b | "Copy Page Link" and "Copy Share Link" (finding 25) | 4ceca7b | Mac File menu, sidebar, collection rows, share popover; iPhone link menu, page menu, Aa |
| 4c | Longest effective range (Paper's note) | c0560b8 | `BitLayoutFragment.swift` (hanging marker), `BitTextView+iOS.swift` (link preview) |
| 4d | Mac gallery cards decoded for their real width (finding 17) | 0446b7f | `CollectionPane+Mac.swift` |
| 4e | Mac sidebar applies the difference instead of `reloadData` (finding 19) | 95de6fc | `SidebarViewController.swift` |

## Proof

**1. Sideways scroll lock (iPhone).** `-BitShow sideways` on "Sideways" (a 10-column table, the Bookshelf as a
gallery embed), scripted straight drags with agent-device (`gesture pan`, 600 ms), page `contentOffset.y` and each
scroller's x logged every frame:

| Drag | Base | Fix |
|---|---|---|
| diagonal, mostly sideways, over the table (-160, -70) | page y fixed, table x -16 → 123 | same |
| same over the gallery embed | page y fixed, gallery x -16 → 123 | same |
| near 45°, more sideways (-130, -110) | page y fixed, table moves | same |
| sideways back, slow (150, 40 over 1.2 s) | page y fixed, table moves | same |
| near 45°, **more vertical** (-110, -130), on the table | **table takes it, page doesn't move** | **page scrolls from the first frame** (y -112 → 0), table stays |
| mostly vertical (-12, -160), starting on the table | page scrolls from the first frame | same |

Straight scripted drags did not reproduce a page wobble on the base build: UIKit already let only the inner pan run
for these. What the base got wrong was a mostly vertical drag that starts on a table: the table took it. With the
fix the axis is decided once, at the start, by one rule both pans share. A real finger's curved path may still be
what the owner saw wobble; the fix covers it the same way (only one pan can begin). Per-drag
summaries: `logs/sideways-iphone-base.txt`, `logs/sideways-iphone-fix.txt`.

**1. Mac.** Not recorded: the screen was locked, so no real input reaches any window, and synthesized scroll
events posted inside the app don't drive AppKit's gesture tracking (the first event scrolls the table 9 pt, the
rest are ignored). The recipe is ready: `-BitShow sideways` logs where to swipe and floats its window;
`tools/swipe.swift <pid> <x> <y> <dx> <dy>` sends a phased trackpad swipe with momentum, only if the topmost
window at the point is that pid's. No Mac change was made (the brief says: record first). The gallery embed on
the Mac wraps into rows and doesn't scroll sideways; only tables and a table-view embed do.

**2. Sheets.** First test, as asked: an opaque root background alone. A *system* color (`.systemBackground`) on the
presented view is still drawn as glass at the medium height on iOS 27 (the Aa root already had one, and putting it
on the navigation controller too changed nothing); a *fixed* color is drawn as it is
(`screenshots/aa-dark-medium-system-vs-fixed-color.png`). Settings was already a stock inset-grouped form and was
glass too, so rebuilding Aa as a list wouldn't have helped. The fix: the sheet's view gets `.systemBackground`
(Aa) or `.systemGroupedBackground` (Settings) resolved for its own traits, and again on a light/dark switch. Eight
screenshots in `screenshots/` (`aa-` and `settings-`, `light`/`dark`, `medium`/`large`), with the two "before"
shots. Aa stays undimmed: opaque, it reads well with the page live above.

**3. Image viewer.** `-BitShow viewer` on "Photos" (48 attachments), agent-device:

| | Base | Fix |
|---|---|---|
| swipe down (300 pt over 0.9 s) | stays open | closes |
| pinch (0.4) | closes (Quick Look's own) | closes |
| page 5 images, then swipe down | n/a | closes into image 6 (item 5), page scrolled to it |

A very fast swipe down (380 pt in 0.35 s) didn't close it in one try; the normal-speed one did every time.

**4e. Sidebar (5,000-page vault, `-BitSeedPages 5000`, `vault` bench, 3 rounds alternating base and fix, 15 edits each):**

| | Base | Fix |
|---|---|---|
| title edit, store to window drawn (`treeAfterEditMs`), median | 100.6 ms (96–114) | 42.1 ms (40–63) |
| sidebar's own part: title edit | 6.1 ms | 7.4 ms |
| sidebar's own part: new page / trash | 6.6 / 6.6 ms | 5.4 / 5.3 ms |

The window no longer rebuilds every visible row. The sidebar's own part of a title edit is 1.3 ms slower: it
snapshots the whole tree and checks closed subtrees for changes (see rend-a-4). `-BitShow sidebartree` (rename,
new page, reorder, move out of an open row, nest a closed row, new page under a closed row, trash, move an open row
with a selected child) checks the outline's rows and levels against the model after each step: all match;
selection is kept; a moved open row stays open (the base closed it and lost the selection).
`logs/sidebartree-mac.txt`.

**4a–4d.** Read and built; no runtime check beyond the builds (a border color, a name, a range lookup, a decode
size). The revision diff's gap row (one of the six places listed) already resolved its fill in `updateLayer`, so
five changed.

## Benches (no regression)

Mac, base (94a8448 + checks) vs fix, three rounds alternating, `-BitBench scroll,imagescroll,typing` on fresh
`-BitSeed -BitSeedM7` stores (p50 / p99 ms, height changes):

| | scroll | imagescroll first sweep | imagescroll | typing latin / korean / structural p50 |
|---|---|---|---|---|
| base | 0.65 / 0.83–0.84, 0 | 0.51–0.54 / 1.01–1.06, 30–57 | 0.48 / 1.00–1.11 | 2.6 / 2.3–2.4 / 2.9 |
| fix | 0.65–0.66 / 0.84–0.86, 0 | 0.51–0.54 / 0.98–1.11, 30–58 | 0.48 / 0.98–1.01 | 2.6 / 2.3 / 2.9 |

(The first-sweep height changes swing between 30 and 57 on both builds from run to run.) These ran before the
last sidebar change, which touches nothing these benches use.

iPhone `pagescroll` on "Sideways", before and after item 1, three rounds alternating (p50 / p95 / p99 ms, dropped):
base 3.37–3.56 / 10.1–11.2 / 13.3–14.0, 1.8–2.4 %; fix 3.31–3.47 / 9.0–10.2 / 12.3–12.7, 1.0–1.4 %.

BitKit: 91 tests pass. Both apps build at the head.

## Proposed decisions

- **rend-a-1.** Opaque sheets only where the content is dense (Settings, Aa). The date pickers and the other
  fitting sheets stay stock glass at their partial height; say if they should match (one argument to
  `presentFitting`).
- **rend-a-2.** In the Mac share popover the button stays "Copy" (it sits next to the link); its tooltip and
  accessibility name say "Copy Share Link".
- **rend-a-3.** No Mac sideways change until a real trackpad recording shows a wobble (`-BitShow sideways` +
  `tools/swipe.swift`, screen unlocked).
- **rend-a-4.** Accept the sidebar's +1.3 ms on a title edit for −58 ms end to end; if it matters later, snapshot
  only the open part of the tree and mark closed rows dirty instead of walking them.

## Left

- Mac item 1: the wobble recording (screen locked).
- The iPhone checks write `tmp/bitcheck.log` in the app container; stderr is lost once agent-device's launch
  console closes (and writing to it then ended the process), so use the file.
