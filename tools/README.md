# tools

Scripts for testing the Mac app with real input and taking real screenshots
(PLAN M1-24, M2-6). They need Screen Recording and Accessibility for the
terminal. Every launch uses a scratch store (`-BitDatabase`, `-BitSeed`), never
your notes.

| Tool | What it does |
|---|---|
| `macshot.sh <show> <out.png> [light\|dark]` | Launches the Release app on a fresh seeded store, opens `-BitShow settings\|icon\|quickopen\|completion\|trash`, screenshots it, quits |
| `shot.sh <out.png> [title] [pad]` | Screenshots bit's windows only (ScreenCaptureKit filtered to bit), including popovers and child panels over the window; other apps never appear |
| `realinput.swift ime\|clicks <pid>` | Real 2-Set Korean typing next to hidden markers, and real clicks deep in the long note (HID `CGEvent`s + AX to place and read the caret). Run the app with `-BitInputSource com.apple.inputmethod.Korean.2SetKorean` |
| `jumps.swift <pid>` | ⌘↓ / ⌘↑ with real key events; checks the caret stays visible |
| `axdump.swift <pid>` | Dumps the AX tree (to find elements) |

Run a Swift script with `swift tools/<name>.swift …` or compile it with
`swiftc -O`. HID events go to the frontmost app: the scripts bring bit to the
front first and stop if they can't.
| `axedit.swift <pid> <find> <replace>` | Edits bit's open page through Accessibility (a normal, undoable edit in bit only; no keystrokes reach other apps). Used for sync latency and offline-merge tests |
| `bench-typing.sh [runs]` | The Mac typing benchmark, N runs, Latin / Korean / structural p50s |

Note: the iOS Simulator's app is also a host process named `bit`; target the
Mac app with `pgrep -f "Release/bit.app/Contents/MacOS/bit"`.

`-BitBackground YES` launches the app without activating it, so checks run
while you use the Mac (the typing benchmark uses it). `-BitShow spelling`,
`tabletest`, `images -BitImages <dir>`, `print`, `export` drive M3 features
without keystrokes and log what they find.

M4 flags: `-BitSeedCollection N` (a "Big collection" with N rows), `-BitCollectionKind table|list|gallery|calendar`
(the view shown), `-BitBench collection` (open, scroll sweep, sort + filter at N rows),
`-BitSharePage "<title>[:snapshot|live|off]"` (share a page on a scratch vault without clicks).
`-BitDemo YES [-BitDemoPhotos <dir>] [-BitDemoPDF <file>]` adds the feature tour
("Start here", pinned, and a page per feature) to whatever store it runs on;
it skips if "Start here" already exists. Added to your own vault on 2026-11-29.

M5 flags: `-BitSeedJournal N` (N daily notes before today, a few lines each, some tasks and a
weekly repeating one), `-BitPage journal|tasks` (open the journal stream or Tasks),
`-BitBench journal` (Mac: open the stream, then a scroll sweep over every day).
Screen Time can shield bit's window from `shot.sh`; `-BitSnapshot <png> -BitQuitAfterSnapshot YES`
draws the window from inside the app instead (stock checkboxes may be missing in it).

M5 checks (Opus B): `-BitShow cursors` logs the cursor each overlay part resolves to
(collection panes, `bit-view` blocks, the properties grid, tables); `-BitShow hits`
sends in-process clicks (never system events) to their parts and logs what opened.
`-BitDelayImages N` decodes photos N seconds late, to see the loading skeletons.
