# M1 results (local notes, both apps), 2026-11-29

Machine: macOS 27.3, Xcode 27.3 beta 2, Swift 6.4.4, GRDB 7.12.0. The Mac was unlocked this time, with Screen Recording and Accessibility granted, so the M0 carry-overs ran with real input.
iOS: iPhone 17 Simulator (iOS 27.3) **and a physical iPhone 17** (iOS 27.3, free provisioning profile).

Raw data:
- [bench-mac-release.json](bench-mac-release.json)
- [bench-ios-sim-release.json](bench-ios-sim-release.json)
- [bench-iphone17-device-release.json](bench-iphone17-device-release.json)
- [real-ime-mac.json](real-ime-mac.json) and [real-clicks-mac.json](real-clicks-mac.json)
- Typst on device: [typst-device-ny.pdf](typst-device-ny.pdf), [typst-device-sf.pdf](typst-device-sf.pdf)
- Screenshots: [screenshots/](screenshots/)

## How to rerun

```sh
xcodegen && Packages/TypstKit/build-xcframework.sh     # once
cd Packages/BitKit && swift test                       # 12 tests: parser, store, merge, sync
xcodebuild -scheme BitMac -configuration Release -derivedDataPath build/dd build
# A scratch, seeded store (never your notes): -BitDatabase /tmp/x.sqlite -BitSeed YES [-BitSeedExtra 40]
open -n build/dd/Build/Products/Release/bit.app --args -BitDatabase /tmp/b.sqlite -ApplePersistenceIgnoreState YES \
  -BitBench ime,open,scroll,caret,typing,menus,vsync -BitQuitAfterBench YES
# Export check: -BitExportMarkdown /tmp/x.zip     PDF: -BitExportPDF x.pdf -BitFont ny|sf (relative = tmp/ on iOS)
# Real 2-Set typing in this editor only: -BitInputSource com.apple.inputmethod.Korean.2SetKorean
```

The real-input scripts (HID `CGEvent`s plus AX for caret placement and read-back) are described in §2. They aren't checked in.

## 1. What works

**Store (BitKit).**
- GRDB on SQLite (WAL) with tables `page`, `outbox`, `revision`, `link`, `task` and `meta`, plus a trigram FTS5 index.
- Every mutation writes the page and an outbox op in one transaction. The HLC ticks inside the transaction, so HLC order equals commit order.
- Unsent ops for a page coalesce while you type.
- Titles are derived from the first line; the stored body always starts with `# `.
- Links, dates and tasks are indexed from the body.
- Trash works by subtree, with a 30-day purge.
- Daily notes use UUIDv5 ids and an editable template page.
- Revisions are kept at most every 30 minutes of editing and on merge conflicts.
- `ValueObservation` drives the sidebar, Library, footers and the open page.

**Editor (both platforms).**
- The whole document is laid out after open in idle ~6 ms slices.
- Return continues lists, tasks and quotes. Tab/⇧Tab nest by CommonMark columns, and nested levels are drawn one bullet slot wide.
- Backspace right after a marker removes it.
- ⌘B/⌘I wrap the selection in markdown, ⌘K starts `[[`, ⇧⌘L makes a task.
- Click or tap a checkbox to toggle it; click or tap links and date chips to open them.
- Paste is plain text.
- Markers fade in over 120 ms (not while typing, not with Reduce Motion).
- The caret skips `|p:id` and the hanging `## `. A tap or click right after a bold word or link lands outside the formatting.
- Changes made elsewhere (another window, a rename, a ticked task) are merged into the open text per paragraph.

**Completion.**
- `[[` gives fuzzy results with 초성 (ㄷㅋ → 도쿄), recently opened pages first, and "Create page “…”" last.
- `@` accepts `today`/`tomorrow`/weekday/`dec 3`/`12월 3일`/`내일`/`금요일` and always writes ISO.
- Mac: a child panel holding a stock `NSTableView`. iPhone: the formatting bar turns into a scrollable suggestion strip.

**Mac shell.**
- Sidebar from the store: Today (tasks-left count), Journal (last 30 days), Pinned, and the Pages tree with drag to reorder or nest, inline rename, context menu, and the icon & color popover.
- Navigational back/forward, shown only when there's history. ‹ Today › appears on daily notes.
- Aa popover with font, width, focus mode and counts.
- Search at the top of the sidebar. Clicking it, or ⌘O, opens the Open Quickly panel over it (fuzzy titles plus FTS hits with snippets).
- Backlinks and the "Due today" mirror under the page; word count.
- Trash window; Markdown and PDF export.
- Multiple windows and tabs with restoration.

**iPhone shell.**
- Library: Today ring, Pinned, Recent cards, Pages outline.
- Toolbar search as quick open.
- Context menus with a live page preview. Swipe left to Pin; swipe right to Move or Trash, with Undo.
- Journal calendar sheet, Move sheet, Aa sheet, icon & color sheet, Trash, share-sheet export.
- Day navigation; scene state restoration; "Open to: Library / Today".

**Export.** `.md` files with YAML front matter, page links rewritten as relative Markdown links, one folder per page tree, daily notes in `Journal/`. Zipped with `NSFileCoordinator`'s `.forUploading`, so there's no zip code of our own.

## 2. Measurements compared with M0

20,920-word test document (115,417 UTF-16 units, 1,052 lines).

| | M0 Mac | **M1 Mac** | M0 iPhone Sim | **M1 iPhone Sim** | **M1 iPhone 17 (device)** |
|---|---|---|---|---|---|
| Load → first frame | 89 ms | 124 ms | 139 ms | 112 ms | **40 ms** |
| Idle full layout (work / wall) | – | 159 / 226 ms, 19 slices | – | 190 / 248 ms | 101 / 155 ms |
| Height changes while scrolling | **586** | **0** | **665** | **0** | **0** |
| Largest height jump | 8,843 pt | 0 | 14,867 pt | 0 | 0 |
| Scroller knob moving backwards | 186 frames | 0 | 221 frames | 1 | 1 |
| Scroll frame pacing | main-thread only (locked) | **real vsync 120 Hz: 0 dropped of 1,722, p99 8.33 ms** | 8 dropped of 1,866 (60 Hz) | 9 dropped of 1,867 (60 Hz) | **120 Hz: 2 dropped of 1,867, p99 8.33 ms** |
| ⌘↓ / end jump keeps caret visible | ✓ | ✓ (fixed in M1, see Risks) | ✓ | ✓ | ✓ |
| Go to top | – | ✓ | ✗ (M0-14) | ✓ | ✓ |
| Keystroke at 90% depth, Latin p50 / p95 / max | 2.8 / 3.1 / 4.6 ms | 3.8 / 4.4 / 5.1 ms | – | – | – |
| Korean composition step p50 / p95 / max | 2.2 / 3.1 / 3.4 ms | 3.5 / 4.1 / 4.1 ms | – | – | – |
| Structural edit max | 6.4 ms | 7.5 ms | – | – | – |
| Tap-to-caret 50/90/99% (API) | exact | exact | exact | 72/72 | 72/72 |
| TextKit 1 fallbacks | 0 | 0 | 0 | 0 | 0 |

- **Typing is about 1 ms slower than M0** but still within an 8.33 ms frame. The new per-keystroke work is the caret-visibility rect (the editor now lives in a container view; see §4) and the completion-trigger check. M2 can trim it (see Risks).
- **First frame on the Mac** varies between 108 and 139 ms across runs. The load and full style alone are 65–80 ms, and the rest is page plumbing (session, footer observations). M0 measured a bare text view.
- **The 120 Hz device numbers** need `CADisableMinimumFrameDurationOnPhone`. Without it, an app's own display link is capped at 60 Hz on ProMotion, and the first run showed "50% dropped" with every interval at exactly 16.67 ms.

### Real input on the Mac (M0 carry-overs 1–3)

- **Real 2-Set Korean through the input method** (HID key events, the editor's input source set to 2-Set): **8/8** scenarios give the right text: after a closing `**`, inside bold, before `[[`, after `]]` with the hidden `|p:id`, after `@date`, at a task start, at a heading start (hanging `##`), and inside `*italic*`. The composing syllable is visible mid-composition (screenshot taken while composing).
- **Real mouse clicks** at 50%, 90% and 99% of the long note, a quarter of the way into a random visible character: **31/31 exact**. Links and checkboxes were skipped, and so was the band under the toolbar, where clicks hit the toolbar.
- **Vsync:** 120 Hz, 0 dropped of 1,722 (table above).
- **Window chrome screenshots:** real ones are in [screenshots/](screenshots/), including popovers, panels, the long sidebar, and scrolled text under the soft edge.

### Device checks (PLAN §16)

- **Taps deep in the long note:** 72/72 exact (API hit test on the device).
- **Typst with system fonts on a real device:** works. New York takes 28 ms (`NewYork.ttf`, `NewYorkItalic.ttf`, bundled Nanum). SF Pro takes 72 ms and loads `SFUI.ttf` and `AppleSDGothicNeo.ttc` from the system. So system font files are readable on a device, not only in the Simulator.
- **Real Korean typing by hand on the phone:** composition stayed visible, nothing was lost, and "everything else worked out great". The test surfaced tap-precision problems, all fixed after it (M1-16):
  - a tap right after bold "quiet" put 한글 *inside* the bold;
  - a tap just right of a checkbox toggled it;
  - a tap just past a link opened it.
- **Still open:** a report that the title "pill" appeared twice when tapping a link on the iPhone. Back buttons are now chevron-only (no title), which removes the duplicate pill during the push. Not reproduced in the Simulator.

## 3. Screenshots

| | |
|---|---|
| Mac, light | [mac-sample-light.png](screenshots/mac-sample-light.png) · [mac-today-light.png](screenshots/mac-today-light.png) |
| Mac, dark | [mac-sample-dark.png](screenshots/mac-sample-dark.png) · [mac-long-sidebar-dark.png](screenshots/mac-long-sidebar-dark.png) · [mac-scrolled-soft-edge-dark.png](screenshots/mac-scrolled-soft-edge-dark.png) |
| Mac popovers and panels | [mac-sidebar-search-open.png](screenshots/mac-sidebar-search-open.png) · [mac-aa-popover.png](screenshots/mac-aa-popover.png) · [mac-quick-open.png](screenshots/mac-quick-open.png) · [mac-completion.png](screenshots/mac-completion.png) · [mac-icon-picker.png](screenshots/mac-icon-picker.png) |
| iPhone | [iphone-library.png](screenshots/iphone-library.png) · [iphone-search.png](screenshots/iphone-search.png) · [iphone-today.png](screenshots/iphone-today.png) · [iphone-completion.png](screenshots/iphone-completion.png) · [iphone-formatting-bar.png](screenshots/iphone-formatting-bar.png) · [iphone-task-tapped.png](screenshots/iphone-task-tapped.png) |
| Typst on device | [typst-device-sf.png](typst-device-sf.png) |

## 4. Findings

- **macOS 27's toolbar draws a hard backing over the content under it**, even at rest. Our page painted `textBackgroundColor` (30/30/30), so the toolbar band (37/38/37) showed. Finder looks seamless because its content shows the window background. Fix: the page draws no fill. A zero-height top `NSSplitViewItemAccessoryViewController` with `preferredScrollEdgeEffectStyle = .soft` gives the progressive blur once text scrolls under the toolbar. Window-level `titlebarSeparatorStyle = .none` removes the effect entirely and breaks the content inset, so don't use it.
- **TextKit 2's `NSTextView` only scrolls to a range when it is the scroll view's document view.** The page footer (backlinks, agenda) required a container document view. After that, ⌘↓, find and caret moves stopped scrolling. Fix: `scrollRangeToVisible` computes the rect from TextKit 2 segments and calls `scrollToVisible`. Non-mouse selection changes keep the caret visible; merges from elsewhere never scroll.
- **A jump into text the idle layout hasn't reached lands on an *estimated* position** (38,615 pt where the real one is 41,340). Fix: a jump past the laid-out offset finishes the layout first (a one-time cost, about 120 ms on 20k words).
- **On iPhone, the content size stays the estimate after a chunked full layout** until the viewport lays out again. Fix: `textViewportLayoutController.layoutViewport()` on completion, through a hook observers can't replace.
- **Sidebar footer geometry must be reported after layout, never from inside it.** Changing the footer's constraints from `viewDidLayout` recursed into AppKit's layout until it trapped (`EXC_BREAKPOINT`).
- **With no text, the caret takes the view's own font** (12 pt), not the typing attributes. An empty view now takes the title's font: 38 pt on a new page.
- **NSOutlineView type-select:** keys reaching the sidebar select rows by name. During the first real-input attempt, focus was in the sidebar and keystrokes "navigated" the window. This is stock behavior, not a bug, but expect it.

## 5. Not done in M1 (moved)

- The keyboard bar rework (your note): keep only the items you'd actually use, and see if the black keyboard-style background can go.
- A redesign of every Mac popover and search screen (your note): Aa, icon picker, Open Quickly, completion, Trash.
- Both are in PLAN §16 "M1 follow-ups".
- No revision restore UI yet. Revisions are written (edit snapshots, merge losers).
- Slash commands (`/table`, `/date`) are not in M1. They move to M3 with tables.
- No share link in the Aa popover until M4 (it needs the server).
