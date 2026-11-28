# M0 results (spikes), 2026-11-29

Machine: macOS 27.3 (26C5047e), Xcode 27.3 beta 2, Swift 6.4.4, Rust 1.100.1, wrangler 4.169.0.
iOS: iPhone 17 Simulator, iOS 27.3. No physical device (device builds need a Development Team).
The Mac was locked with the display asleep for this whole session. That shaped three measurements (see "Not yet verified").

Raw data: [bench-mac-release.json](bench-mac-release.json), [bench-mac-debug-caret.json](bench-mac-debug-caret.json), [bench-ios-sim-release.json](bench-ios-sim-release.json). Screenshots: [screenshots/](screenshots/). PDFs: [pdf/](pdf/).

## How to rerun

```sh
xcodegen && Packages/TypstKit/build-xcframework.sh          # once; the xcframework is not committed
xcodebuild -scheme BitMac -configuration Release -derivedDataPath build/dd build
build/dd/Build/Products/Release/bit.app/Contents/MacOS/bit -BitPage sample -BitBench ime,open,scroll,caret,typing,menus -BitQuitAfterBench YES
# Mac screenshot (print path): -BitPage sample -BitFont ny -BitAppearance dark -BitSnapshot /tmp/x.png -BitCaretAfter "**qu"
# PDF: -BitExportPDF /tmp/x.pdf -BitFont ny
# Fallback guard self-test: -BitTripTextKit1 YES
cd Packages/BitKit && swift test                              # parser + sync tests
cd Server && npm install && npm run dev                       # then: cd Packages/BitKit && swift run bit-sync-probe
```

On iPhone, pass the same arguments as launch arguments. The report is written to the app's `tmp/bit-bench.json`.

## 1. Editor

Test document: 20,920 words, 115,417 UTF-16 units, 1,052 lines (`SampleDocuments.longDocument()`), with Korean, links, tasks, code and quotes.

| | Mac (Release) | iPhone Sim (Release) |
|---|---|---|
| Full parse | 2.4 ms | 1.8 ms |
| Full style (attributes) | 26.7 ms | 24.9 ms |
| Load → first frame | 89 ms | 139 ms |
| Incremental parse per keystroke | 0.2 ms | – |
| Keystroke at 90% depth (insert + parse + restyle + layout + display) | p50 2.8 / p95 3.1 / max 4.6 ms | – |
| Korean composition step at 90% depth | p50 2.2 / p95 3.1 / max 3.4 ms | – |
| Structural edit (newline, `**`, opening a ``` fence) | p50 2.9 / max 6.4 ms | – |

### Scrolling (40 pt per frame, top to bottom)

| | Mac, estimated layout | Mac, full layout | iPhone, estimated | iPhone, full layout |
|---|---|---|---|---|
| Frame work p99 / max | 1.6 / 2.5 ms | 0.7 / 1.3 ms | 16.7 / 47.7 ms (vsync) | 16.7 / 16.7 ms |
| Dropped frames | 0 | 0 | 8 / 1,866 (0.4%) | 0 |
| Document height changes | **586** | 0 | **665** | 0 |
| Height range | 27,492 → 44,797 pt | 42,205 pt | 40,947 → 78,177 pt | 75,359 pt |
| Largest single jump | **8,843 pt** | 0 | **14,867 pt** | 0 |
| Frames where the scroller knob moved backwards | **186 (18%)** | 0 | **221 (12%)** | 1 |
| Cost of `ensureLayout(documentRange)` | – | 121 ms | – | 113 ms |

On the Mac, frame cost is main-thread work per step (scroll, layout and display, forced synchronously), because the locked screen gives no vsync. On iOS it is display-link intervals at 60 Hz in the Simulator.

**Finding:** TextKit 2's estimated document height is the real problem, as the research predicted. Scrolling is cheap, but the scroller is unusable: the knob runs backwards and the height jumps by up to a third. Laying out the whole document once (about 115–120 ms for 20k words) removes it completely.
**Decision:** lay out the whole document after open, in idle chunks (M1).

### Jumps
- Mac: ⌘↓ / ⌘↑ (`moveToEndOfDocument` / `moveToBeginningOfDocument`) keep the caret visible, with and without full layout.
- iPhone: after scrolling to the end, `scrollRangeToVisible(NSRange(0,0))` does **not** scroll back to the top on a TextKit 2 `UITextView`, even after full layout (offset stays around 70,000 pt). In M1, use `setContentOffset` for "go to top".

### Tap-to-caret deep in the document
Character hit-testing in a freshly opened document, scrolled to 50%, 90% and 99% without full layout. The test taps a quarter of the way into a random visible character and expects the caret before it.

| | 50% | 90% | 99% |
|---|---|---|---|
| Mac `characterIndexForInsertion(at:)` | 24/24 exact | 18/18 | 21/21 |
| iPhone `closestPosition(to:)` | 24/24 exact | 24/24 | 24/24 |

Real taps in the Simulator (agent-device) landed on the tapped word; UIKit snaps to word boundaries as usual. The FB15241823 symptom (caret thousands of words away) did not reproduce.

### Korean IME next to hidden markers
Protocol-level replay of the exact NSTextInputClient / UITextInput calls that 2-Set and 3-Set input methods make. The calls are `setMarkedText` for each jamo, then commit, plus backspace inside a syllable.

| Scenario (Mac: 8, iPhone: 4) | Text correct | Restyles while composing | Marked text ever invisible | Style after commit |
|---|---|---|---|---|
| after closing `**`, inside bold, before `[[`, after `]]` (hidden `\|p:id`), after `@date`, at task start (hidden `- [ ] `), at heading start (hanging `##`, with backspace), inside `*italic*` | all ✓ | 0 | 0 | ✓ (semibold inside bold, italic inside italic, regular after a span) |

Restyling is deferred while composing (18–26 deferred flushes per scenario) and applied right after commit.

### Guardrails
- TextKit 1 fallbacks in every run: **0**. The guard is proven to fire: `-BitTripTextKit1` touches `layoutManager`. A Release build counts the fallback; Debug asserts.
- AI off. With `writingToolsBehavior = .none` the context menu has no Writing Tools, only the classic spelling and grammar items. **AppKit still injects a full Writing Tools submenu (Proofread, Rewrite, Summarize…) into the Edit menu.** `EditMenuCleaner` removes it by selector. iOS menus were not audited.

## 2. Fonts
- Core Text cascade lists **honor a matrix scale but ignore the entry's size and the matrix translation**. So Hangul can be scaled (0.93, matching Apple's own SF + SD Gothic Neo ratio) but its baseline cannot be nudged. Fixed per-block line heights keep mixed lines even instead.
- Hangul has no italics, so `*강조*` was invisible. Italic now adds a synthetic oblique (0.2 skew) to the Hangul cascade entry: Nanum Myeongjo for New York, Apple SD Gothic Neo for SF Pro.
- System UI fonts (`.NewYork-*`, `.SFNS-*`) must be reached through descriptors; looking them up by name returns Times New Roman.

## 3. Typst
| | Mac | iPhone Sim |
|---|---|---|
| Sample note → A4 PDF, New York | 35 ms | 67 ms warm (123 ms first) |
| SF Pro (loads Apple SD Gothic Neo .ttc) | 137 ms | – |
| Static library (per slice) | 94 MB | 94 MB |
| Release app | 62 MB | 62 MB |

- typst 0.15.1 compiles and links for macOS arm64, iOS arm64 and iOS Simulator arm64 without patches. A clean build of the 3 slices takes 3 minutes.
- System New York, SF and SD Gothic Neo files load on both platforms, read straight from `/System/Library/Fonts`. Variable-font weights render; bold is real.
- Hangul is scaled 0.93 in print too (`#show regex("[\p{Hangul}]+")`).
- Risk: about 55 MB of binary per app. Most of it is Typst itself, plus the typst-assets fonts and syntax data. Not a problem for a personal Xcode install. Revisit in M3: drop typst-assets fonts, strip.

## 4. Server
`wrangler dev` with the Vault Durable Object (SQLite, WebSocket hibernation, `ping` auto-response). `swift run bit-sync-probe` checks:
- seqs assigned in push order;
- the other device receives ops in order, with the same seqs, and the sender is not echoed;
- a re-sent op is acked with its original seq and not re-broadcast;
- `SyncState` stays contiguous;
- HLC order holds across devices;
- a late device's `?since=` backlog equals `GET /api/ops?since=`;
- the log survives a restart and seqs continue.

Latency (local): push→ack p50 3.3 ms, push→other device p50 3.4 ms.

## Not yet verified (the Mac was locked)
1. **Real Korean input method on the Mac.** Key events sent to the window came out as `gks`, because a locked session forces secure input and bypasses the IM. Protocol replay passes. Rerun with Debug ▸ Run Editor Benchmarks when unlocked (it switches this text view's input context to 2-Set itself), and type by hand. 3-Set is not enabled on this Mac.
2. **Real mouse clicks on the Mac.** Synthesized `sendEvent` clicks were ignored while locked. The hit-test API is exact.
3. **Vsync frame pacing on the Mac and window chrome screenshots.** The Mac screenshots come from the print path, so they have no titlebar or toolbar. `screencapture` needs Screen Recording permission for the terminal.
4. A physical iPhone. Needs a Development Team for signing.
