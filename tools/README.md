# tools

Scripts for testing the Mac app with real input and taking real screenshots
(PLAN M1-24, M2-6). They need Screen Recording and Accessibility for the
terminal. Every launch uses a scratch store (`-BitDatabase`, `-BitSeed`), never
your notes.

| Tool | What it does |
|---|---|
| `macshot.sh <show> <out.png> [light\|dark]` | Launches the Release app in the background on a fresh seeded store, opens `-BitShow settings\|icon\|completion\|trash`, screenshots that process, quits it (by its pid; another bit keeps running) |
| `shot.sh <pid> <out.png> [title] [pad]` | Screenshots the windows of process `<pid>` only (ScreenCaptureKit filtered to that process), including popovers and child panels over the window; other apps, and any other bit (your notes), never appear |
| `realinput.swift ime\|clicks <pid>` | Real 2-Set Korean typing next to hidden markers, and real clicks deep in the long note (HID `CGEvent`s + AX to place and read the caret). Run the app with `-BitInputSource com.apple.inputmethod.Korean.2SetKorean` |
| `jumps.swift <pid>` | ⌘↓ / ⌘↑ with real key events; checks the caret stays visible |
| `axdump.swift <pid>` | Dumps the AX tree (to find elements) |
| `axedit.swift <pid> <find> <replace>` | Edits bit's open page through Accessibility (a normal, undoable edit in bit only; no keystrokes reach other apps). Used for sync latency and offline-merge tests |
| `swipe.swift <pid> <x> <y> <dx> <dy> [steps]` | A trackpad swipe (scroll events with phases, then momentum) at a point, only if the topmost window there is `<pid>`'s; with `-BitShow sideways`, which logs where to swipe. Needs the screen unlocked |
| `hotreload/run.sh [launch args]`, `hotreload/wait.py <file>` | iPhone Simulator hot reload (InjectionLite, injected, never linked): see CLAUDE.md |
| `bench-typing.sh [runs]` | The Mac typing benchmark, N runs, Latin / Korean / structural p50s |
| `weight-measure.swift [sheet.png]` | How heavy Korean reads next to Latin for each Nanum Myeongjo cut under each New York weight: ink per em² and stem width, Korean over Latin, against SF with Apple SD Gothic Neo as the reference. Core Text into a bitmap, no app; with a path it also draws every pairing in light and dark |

Run a Swift script with `swift tools/<name>.swift …` or compile it with
`swiftc -O`. HID events go to the frontmost app: the scripts bring bit to the
front first and stop if they can't.

Note: the iOS Simulator's app is also a host process named `bit`, and your own
bit may be running: never `pkill -x bit`. Launch the binary yourself
(`…/bit.app/Contents/MacOS/bit -BitDatabase … -BitBackground YES &`) and use `$!`.

Screen Time can shield bit's window from `shot.sh`; `-BitSnapshot <png> -BitQuitAfterSnapshot YES`
draws the window from inside the app instead (stock checkboxes may be missing in it).

## Launch flags

Every flag the apps read, parsed once in `Apps/Shared/LaunchOptions.swift`. What a
test launch does is decided in `Apps/Mac/LaunchHooks.swift` and `Apps/iOS/LaunchHooks.swift`.
Use them on scratch stores only (`-BitDatabase`). Sync and share links don't start
while a launch benchmarks or exports (`-BitBench`, `-BitExportPDF`, `-BitExportMarkdown`).

**Store and sync**

| Flag | What it does |
|---|---|
| `-BitDatabase <path>` | A separate store (a relative path goes to tmp/). Its sync token lives in its own `meta` table, not the Keychain |
| `-BitServer <url>` | The sync server (also read as a `BitServer` default), e.g. `http://127.0.0.1:8787` for `wrangler dev` |
| `-BitDevSignIn YES` | Signs in without a browser (wrangler dev only) |
| `-BitSyncLog YES` | Sync's log on stderr, and in `<database>.synclog` next to a scratch store (Nearby's too: `peers:` and `peer <device>:` lines) |
| `-BitSharePage "<title>[:snapshot\|live\|off]"` | Shares a page on a scratch vault without clicks (prints `BITSHARE`) |
| `-BitSoak YES` | Mac, scratch stores only: the agent socket also takes `soak.move {id, parent, index}`, `soak.trash {id}`, `soak.restore {id}`, `soak.deleteForever {id}` and `soak.peers {on}` (Nearby off or on), for `research/perf/soak/soak.py` |

**Seeding** (`App.prepare`)

| Flag | What it does |
|---|---|
| `-BitSeed YES` | The sample pages |
| `-BitSeedExtra N` | N extra empty pages |
| `-BitSeedCollection N` | A "Big collection" with N rows (the M4 `collection` benchmark), and "Big embeds", a page with two `bit-view` blocks of it (table and gallery; the iPhone `pagescroll` / `editoropen` benches of M6-9) |
| `-BitSeedJournal N` | N daily notes before today, a few lines each, some tasks and a weekly repeating one (M5 benchmark) |
| `-BitSeedM6 YES` | M6's samples on the `-BitSeed` Bookshelf: author pages linked from an "Author page" column, a row template, named views (grouped by Status, a filtered list matching Any, a gallery grouped by Tags, a dated table, the calendar), tagged pages, three saved searches (Travel, Novels, Sync notes) |
| `-BitSeedM7 YES` | M7's samples: "Kyoto in November" (headings, a link to its own heading and to "Packing list › Shoes", an image at 340 pt with a caption, a captioned gallery of three drawn photos, two earlier versions) and "Packing list". Mac `-BitShow split\|headinglink\|linkpreview\|imageresize\|imagedrag\|imagemenu\|revisiondiff` with `-BitPage "Kyoto in November"`; a sheet also goes to `<png>-sheet.png` with `-BitSnapshot` |
| `-BitSeedElements YES` | "Markdown elements" (made once, on a `-BitSeed` store): every element the editor draws on one page (headings 1 to 6, Latin, Korean and mixed paragraphs, inline styles, lists, tasks, quotes, code, a table, a rule, an image with a caption, math, a footnote, the Bookshelf embed), for the design review's screenshots (research/design-review) |
| `-BitDemo YES [-BitDemoPhotos <dir>] [-BitDemoPDF <file>]` | The feature tour ("Start here", pinned, and a page per feature) on whatever store it runs on; skipped if "Start here" exists. Added to your own vault on 2026-11-29 |

**What shows**

| Flag | What it does |
|---|---|
| `-BitPage <title>\|sample\|long\|today\|journal\|tasks` | The page (a title prefix) or place to open |
| `-BitFont ny\|sf` | The editor font (Mac: for pages without their own; iPhone: every editor until its page's settings change); also the `-BitExportPDF` face |
| `-BitAppearance dark\|light` | Dark or light, whatever the system uses |
| `-BitBackground YES` | Mac: launches without activating, so checks run while you use the Mac (the typing benchmark uses it) |
| `-BitWindowSize <w>x<h>` | Mac: the first window's content size, e.g. `760x820`; the saved window frame is neither read nor written (screenshots at a width) |
| `-BitNoWindow YES` | Mac: no window at launch (what the `bit` tool passes when it starts the app for a write); clicking the Dock icon opens today's note |
| `-BitCollectionKind table\|list\|gallery\|calendar` | The view every collection shows |
| `-BitCollectionGroup <property>` | iPhone `collection` bench: the view is grouped by that column (left out: not grouped) |
| `-BitDelayImages N` | Images decode N seconds late, to see the loading skeletons |

**Screenshots and checks** (Mac unless noted). One action per launch; when several
are given, the first in this order wins: `-BitShow cursors|hits`,
`-BitShow propreorder|addproperty`, `-BitSnapshot`, any other `-BitShow`,
`-BitExportMarkdown`, `-BitExportPDF`, `-BitBench`. `-BitInputSource` combines with any of them.

| Flag | What it does |
|---|---|
| `-BitShow cursors` | Logs the cursor each overlay part resolves to (collection panes, `bit-view` blocks, the properties grid, tables) |
| `-BitShow hits` | Sends in-process clicks (never system events) to those parts and logs what opened |
| `-BitShow propreorder\|addproperty` | The properties grid mid-drag, or the Add Property sheet completing "Ta" (with `-BitSnapshot <png>`, the sheet also goes to `<png>-sheet.png`). iPhone: the Reorder and Add Property sheets |
| `-BitShow settings\|icon\|quickopen\|completion\|trash\|print\|export` | Opens that panel for a screenshot (`trash` first trashes two sample pages) |
| `-BitShow view:<name>\|filters[:<view>]\|collectionbar\|template` | M6 on the open collection: show the view with that name; open the filter editor (logs its rows and what it reads back as `filters:`); log the bar's items and switcher segments (`collectionbar:`; segmented controls and push buttons don't draw in `-BitSnapshot`); open its row template |
| `-BitShow newpage\|emptycaret\|spelling\|tabletest\|images` | M2/M3 checks that log what they find (`images` inserts the files in `-BitImages <dir>`) |
| `-BitShow search\|journal\|tasks\|undo` | iPhone: the Library's search, the journal, Tasks; `undo` checks page and text undo without gestures (logs `BITCHECK undo:`) |
| `-BitShow views\|tablegroups\|gallerygroups\|filters\|pagelink\|searches\|savedsearch\|import\|pastemd` | iPhone, M6 on a `-BitSeed` store (`Apps/iOS/LaunchHooks+M6.swift`): the Bookshelf's named views (a grouped list), the table or gallery grouped by Status, the filter sheet, a row's page link, the Library's saved searches and one's results, two `.md` files with front matter imported, a `.md` file pasted into a page (logs `BITCHECK pastemd:`) |
| `-BitShow photos\|gallerymove\|gallerydrop\|headings\|headingcomplete\|revert` | iPhone, M7 on a `-BitSeed` store (`Apps/iOS/LaunchHooks+M7.swift`): "Photos" (made once: 12 sections of a captioned image, some at a width, and a captioned gallery of three; later launches reach it with `-BitPage Photos`, the `pagescroll` bench page) opened; image moves without gestures, then two undos (logs `BITCHECK gallerymove:`); the drop bar a drag shows; "Trip plan" and "Heading links" (made once) opened, or with `[[Trip plan#d` typed; the sample page's Revert To sheet with an older version kept |
| `-BitShow handoff` | iPhone, M9 (`Apps/iOS/LaunchHooks+M9.swift`) on a `-BitSeed` store: the place activity (`dev.ij5.bit.page`) as the top screen changes (a page, Tasks, the Library), then a continued activity for the long note at line 120 and at line 40, and an unknown page: which screen is on top, the line at its top, the restoration activity (`BITCHECK handoff:`; with `-BitSyncLog YES` every place change logs too) |
| `-BitShow nearby\|handoff` | Mac, M9 (`Apps/Mac/LaunchHooks+M9.swift`): with a device connected (two scratch instances signed in to the same `wrangler dev` vault, `-BitSyncLog YES`), logs the sidebar menu and File menu's Open on <Device> items and sends that device an `open` for the open page at line 2 (`BITCHECK nearby:`; the other instance logs `peers: open`); the window's Handoff activity (`BITCHECK handoff:`) |
| `-BitShow blockundo\|headinglink\|pagelinkhash\|agents` | iPhone, M8 (`Apps/iOS/LaunchHooks+M8.swift`): on "Table undo" (made once) types, edits a table cell as the table sheet does, then undoes and redoes twice (logs `BITCHECK blockundo:`, with any text UIKit rewrote); "Heading test" (made once) opened at a heading far down, then a same-page heading link followed (logs the offset and whether the keyboard came up); the page-link picker's rows for `C#`; Settings open (its Agents row needs `-BitServer http://127.0.0.1:8787 -BitDevSignIn YES`) |
| `-BitShow sheet:date\|aa\|icon\|pagelink\|revision\|table\|views\|pdf\|settings` | iPhone, on a `-BitSeed` store (asks-4, `Apps/iOS/LaunchHooks+Asks.swift`): that sheet opened over the sample page (Settings over the Library), for a screenshot at its partial height (`pdf` is large only). Filters, Add Property and Reorder Properties: `filters`, `addproperty` and `propreorder` (the last two with `-BitPage Piranesi`) |
| `-BitShow overlaps[:before]` | Mac and iPhone, on a `-BitSeed YES -BitSeedElements YES` store (research/design-review): "Overlaps" (made once: chips, marks, quote bars and formulas beside Latin and Korean at every heading and body size, in every block, and pushed along a line so some land at a wrap) and "Markdown elements" opened; every decoration the editor draws is measured against the ink of the glyph before and after it on its line and against its fragment's edge, as the page reads and with the caret on each marker in turn; a pill (a chip, a date, a highlight) must also have the same room left and right of its text, measured from its ink, within half a point; the views over the text are measured against the lines around them (`BITCHECK overlaps:`, `PASS` or `FAIL n`). The Mac measures at the window's width and at 760 pt. `:before` draws chips' padding without reserving it and measures it from advances, as before the design work: the check must fail |
| `-BitShow links[:hover\|:press]` | Mac and iPhone, on a `-BitSeed YES` store: "Links and highlights" (made once: web links, highlights and struck text, in Latin and Korean, in a heading, a list and a quote, and long enough to wrap) opened, for screenshots; with `-BitCaretAfter <text>` the caret goes there. `:hover` (Mac): the first web link as with the pointer on it; `:press` (iPhone): the same held as under a finger |
| `-BitShow tasks:tick` | Mac and iPhone, on a `-BitSeed YES` store: Tasks opened; a task added as its New Task row adds one must show under Today; the first open task that doesn't repeat is ticked and stays, ticked, for a capture (`BITCHECK tasks:`, `PASS` or `FAIL 1`) |
| `-BitShow copylink[:copied\|:toast]` | Mac and iPhone, on a `-BitSeed YES` store, for screenshots of the link copy component: the Aa popover (sheet) with its link capsule as for a shared page; `:copied` right after a copy; `:toast` the pill a menu's Copy Page Link shows |
| `-BitShow gallery[:hover]` | Mac and iPhone, on a `-BitSeed YES` store, with `-BitCollectionKind gallery`: "Prints" (made once: a collection of four pages with a photo and three with text only) opened, for screenshots of the gallery cards; `:hover` (Mac): the first card as under the pointer |
| `-BitShow overlaps:perrun` | As `overlaps`, with only the last fix off: a highlight or a pill takes its height and its baseline from the run it starts on. The check must fail (a highlight that begins with bold stands 3 pt lower than the one beside it; a date's pill and a code pill on one line have different tops) |
| `-BitShow linkclicks` | Mac and iPhone, on a `-BitSeed YES -BitSeedElements YES` store: on "Links and highlights", a web link, a page link and a link in a long line are each clicked (tapped) at the top, the middle and the bottom of their line and must open each time, through a test opener (nothing real opens). Mac: an ⌥-click opens nothing and puts the caret in the link; a click in a link whose source shows moves the caret; a press that drags selects; the right-click menu starts Open Link, Edit Link, Copy Link; Edit Link puts the caret in the link. iPhone: the long-press menu ends in Edit Link; a tap in a link whose source shows opens nothing. A check's window is in the background, so the Mac's presses are handed to the click recognizer's delegate and to the text directly, not through `NSWindow.sendEvent`; the iPhone asks what a tap at each point would open (`BITCHECK linkclicks:`, `PASS` or `FAIL n`) |
| `-BitShow nonwords` | Mac, on a `-BitSeed YES` store: "Not words" (made once: a misspelling in prose, and URLs, a `blob:` reference, link and image destinations, code, math, a tag, a date, a page link and HTML, each with letters no dictionary has); the system checks its spelling, as the page reads and with the caret on the image's line. The misspellings in prose must be marked, nothing else may be (`BITCHECK nonwords:`, `PASS` or `FAIL n`). Needs Check Spelling While Typing on |
| `-BitShow previewblur` | Mac, on a `-BitSeed YES -BitSeedElements YES` store: "Links and highlights" with the preview of its page link up (a page longer than the popover holds), for screenshots of the blur and fade at the preview's bottom |
| `-BitShow sideways` | Mac and iPhone, on a `-BitSeed` store (research/perf/rend-a): "Sideways" (made once: a wide table, the Bookshelf as a gallery embed, text below) opened; logs where the sideways scrollers sit, then the page's y and each scroller's x on every frame one moved (`BITCHECK sideways:`). The Mac logs where to swipe, floats its window, and quits after 40 s (swipe with `swipe.swift`); on the iPhone, drag with agent-device |
| `-BitShow viewer` | iPhone, on a `-BitSeed` store: "Photos" (M7's page) opened and its first image in the viewer; logs whether the viewer is up and on which item, and after it closes which image is in the middle of the page (`BITCHECK viewer:`). Page, swipe down and pinch with agent-device |
| `-BitShow quicksave` | Mac, on a `-BitSeed` store (asks-1): Open Quickly with a query that matches nothing, then ↩ (no saved search may be made, the panel stays); the sample page "Typography" typed, then ↩ (it opens); ↑ onto Save Search, then ↩ (one is made). Logs `BITCHECK quicksave:` ending in `PASS` or `FAIL n`, then quits |
| `-BitShow sidebartree` | Mac, on a `-BitSeed` store: tree changes through the store (rename, new page, reorder, moves into and out of open and closed rows, trash), each followed by whether the sidebar's rows match its model, the rows shown and what is selected (`BITCHECK sidebartree:`), then quits |
| `-BitShow reveal[:long\|:short\|:small\|:keys]\|embedswitch\|blockheights\|decode[:scroll]\|overlaylag\|blockviews\|layoutrepair[:off]` | Mac, the rendering track (`Apps/Mac/LaunchHooks+Render.swift`), logged as `BITCHECK …` with `PASS` or `FAIL n`; with `-BitSnapshot <png>` they take their own captures when done. `reveal`: on "Photos and files" (the demo's, or made from drawn photos), a click in the single image shows its source with the image kept under it (the page may grow by the source's lines only) and a click away puts it back; after each step the text view's height, how far the viewport reaches, and whether AppKit's own fragment views show anything (`:long` 60 more lines, `:short` a 420 pt window, `:small` the image at 360 pt so the page fits the window, `:keys` the selection set directly). `embedswitch`: two `bit-view` blocks of one collection; the first goes through every view, undo, redo, a narrower window: the reserved line against what the pane needs. `blockheights`: a page shorter than the window; the caret in and out of an image and a formula, a first property, a 30-line paste, undo, redo. `decode` (with `-BitDelayImages 1.5`): while late images arrive and fade in, restyles and viewport layouts must stay at 0 and the image fragments must draw; then 200 caret moves through plain text restyle nothing. `decode:scroll` (with `-BitDelayImages 3`): five photos scrolled past as skeletons, arriving off screen; stepping back down, none on screen may still be its skeleton and the page's height must not have changed. `overlaylag`: a line typed above a table and an embed, then the layout pass the display cycle would run: each view's distance from its line in that same frame must be 0. `blockviews`: a table and an embed typed in above three blocks, removed again, then a view switch: every earlier block keeps the very view it had, as tall as its line. `layoutrepair[:off]` (with `-BitPage long`): a change from elsewhere touching the top and the end of the long note, then a scroll to the end counting height changes (0 with the repair; `:off` shows the count without it). None of them saves the window's frame. With `-BitDelayImages`, keep a check to a handful of images: each late one holds a concurrency-pool thread while it waits, and with ten no task's wait returned until they were done |
| `-BitShow surfaces\|embedswitch\|blockviews\|layoutrepair[:off]\|decode[:scroll]\|overlaylag\|reveal[:small\|:hold]\|pixels\|find` | iPhone, the rendering track's checks on a `-BitSeed YES` store (`Apps/iOS/LaunchHooks+Render.swift`), the counterparts of the Mac's above, logged as `BITCHECK …` on stderr and in `tmp/bitcheck.log` of the app's container, ending in `PASS` or `FAIL`. No gestures. `surfaces`: the views UIKit shows the text in, who lays the viewport out, and which call draws a fragment again without a layout. `embedswitch` also narrows the editor to 300 pt and back (a list's rows wrap by the width). `decode` and `decode:scroll` take `-BitDelayImages` as on the Mac; `layoutrepair` takes `-BitPage long`. `reveal:hold` stops with the caret on the image's line, for a screenshot. `pixels`: six pages scrolled down and up in 24 pt steps, edited, and switched to dark and light, with what is on screen hashed along the way (the hashes with and without `-BitRenderBefore YES` must be the same: no paragraph kept a drawing it should have replaced). `find`: Find in Page on the sample page with `-BitQuery` (default "the"), then a scroll, held for a screenshot of the highlights |
| `-BitRenderBefore YES` | Any of the rendering checks, or an iPhone bench, on the rendering as it was before steps C, D and F reached the iPhone: an arriving image restyles its lines, the views over the text are placed a turn after their lines move, an image gives way to its source while the caret is on its line, and every paragraph on screen is drawn again on every scroll step (`FragmentSurfaces` off). For the numbers before |
| `-BitQuery <text>` | What `quickopen`, `completion` (default `\n[[wr`) and iPhone `search` (default `sync`) type |
| `-BitSnapshot <png>` | Draws the window into a PNG once laid out (after any `-BitShow`) |
| `-BitQuitAfterSnapshot YES` | Quits after the snapshot (a visible popover or panel, e.g. Open Quickly, also goes to `<png>-popover.png`) |
| `-BitCaretAfter <text> [-BitSelectThrough <text>]` | The caret after a text, or a selection through another (snapshots, `emptycaret`). iPhone: the caret after the text on the `-BitPage` page, the keyboard up |
| `-BitScrollFraction 0…1` | How far down the page the snapshot is taken |
| `-BitInputSource <id>` | This editor's input source, e.g. `com.apple.inputmethod.Korean.2SetKorean` (real-input tests; the system's isn't touched) |
| `-BitTripTextKit1 YES` | The TextKit 1 guard self-test: touches `layoutManager`, logs, quits |

**Benchmarks and exports**

| Flag | What it does |
|---|---|
| `-BitBench <list>` | Mac: `open,scroll,vsync,caret,typing,menus,ime,collection,journal,imagescroll` (`imagescroll` needs `-BitSeedM7 YES`; `-BitBenchNoCaptions YES` drops the captions); iPhone: `open,scroll,caret,ime,pagescroll,journal,collection,editoropen,searchdismiss,launch,search,memory` (`pagescroll` sweeps the `-BitPage` page, with the first sweep's height changes; `-BitBenchFirstScroll YES` starts it 0.3 s after the page opens instead of 2 s; `journal`, `collection` (open, a 40 pt sweep's step work, three cell edits' store-to-screen round trip; `-BitBenchFiltered YES` adds two Any filters), `editoropen` (the first editor of the process, then a second, of the `-BitPage` page or the sample), `searchdismiss` (closing the Library search), `launch` (process start to the first screen's first frame, with `-BitPage` or the Library), `search` (the Library search on a `-BitSeedPages 5000` vault) and `memory` (the footprint after opening the 50 longest pages) each run alone). Prints a JSON block between `BITBENCH-BEGIN` and `BITBENCH-END` on stderr and writes `tmp/bit-bench.json`. Debug ▸ Run Editor Benchmarks runs `open,scroll,caret,ime,typing`. `-BitBenchGrouped YES` (Mac `collection`): every view of the big collection grouped by Status with two Any filters |
| `-BitQuitAfterBench YES` | Mac only: quits after the report (the iPhone app keeps running) |
| `-BitExportPDF <path> [-BitTemplate simple\|report\|speech\|letter\|handout\|all]` | Renders the sample pages to PDF (with the `.typ` and timings in `.json` next to it); the Mac quits after. Default template `simple` |
| `-BitExportMarkdown <zip>` | Mac: every page as markdown, then quits |

## The `bit` command (M8, the agent API)

`bit.app/Contents/Helpers/bit` (Settings ▸ General ▸ Install Command Line Tool… links it into
`~/.local/bin`). It talks to the app's socket for its store (`agent.sock` next to your notes,
`<database>.sock` next to a scratch store, or `$TMPDIR/bit-agent-<hash>.sock` when that path is too
long for a socket); with the app not running, reads open the database read-only and writes start the
app in the background (`-BitBackground YES -BitNoWindow YES`; a scratch store as its own process).

**Testing: always pass `--database <scratch.sqlite>`** (or `--socket`), never the default store.

```sh
B=build/dd/Build/Products/Release/bit.app/Contents/Helpers/bit
$B --database /tmp/x/bit.sqlite create_page "Hello" --agent test     # starts a scratch app
$B --database /tmp/x/bit.sqlite import Packages/BitKit/Tests/Fixtures/agent/obsidian --dry-run --text
echo '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | $B --database /tmp/x/bit.sqlite mcp
BIT_APP_LOG=/tmp/x/app.log …   # the started app's output
```
The started app quits on `kill <pid>` like ⌘Q (the socket goes with it).

## The agent API against wrangler dev (M8)

`Server/test/agent-api.mjs` runs every remote tool, MCP, read-only, the rate limit, revocation and the
shared import fixtures against `wrangler dev` (never a deployed Worker): `cd Server && npx wrangler dev
--port 8787` (`.dev.vars`: `DEV_AUTH=1`, `ACCESS_TEAM_DOMAIN=`, `ACCESS_AUD=`), then `node test/agent-api.mjs`.
The fixtures' comparison needs a vault that hasn't imported them yet (a fresh `--persist-to`). The
two-engine test: `cd Packages/BitKit && BIT_WRANGLER=http://127.0.0.1:8787 swift test --filter AgentRemoteTests`.

## Nearby (M9)

A scratch store (`-BitDatabase`) advertises and browses `_bit-peer-test._tcp`, never the real
`_bit-peer._tcp`, so a test instance never sees your devices. Two scratch instances on two stores,
both `-BitServer http://127.0.0.1:8787 -BitDevSignIn YES -BitSyncLog YES -BitBackground YES`, find
each other once both are signed in (the first to sign in looks again when it becomes active or within
five minutes; relaunching it is quicker). Edit one through its agent socket
(`bit --database <a> append_daily "…"`) and watch the other's store or log. Stop `wrangler dev` to
see the peer path alone.

The iPhone Simulator takes part the same way (`xcrun simctl launch … dev.ij5.bit -BitDatabase <name>.sqlite
-BitServer http://127.0.0.1:8787 -BitDevSignIn YES -BitSyncLog YES`; its log is `<name>.sqlite.synclog` in the
app's `tmp/`, `xcrun simctl get_app_container booted dev.ij5.bit data`). Peers run only in the foreground:
send it Home and back (agent-device `home`, then `open dev.ij5.bit --foreground`) to stop and restart them,
which also makes it look again for a device that signed in after it. research/m9/e2e-iphone/compare.py
compares the iPhone's store, the Mac's and the server's snapshot.

The convergence fuzz: `cd Packages/BitKit && swift test --filter PeerFuzzTests` (40 seeds);
`BIT_FUZZ_SEEDS=7` or `1-200` for others, `BIT_FUZZ_NO_PEERS=1` for server sync alone,
`BIT_FUZZ_WATCH=<token>`, `BIT_FUZZ_WATCHPAGE=<id suffix>`, `BIT_FUZZ_WATCHHLC=<clock>` to trace a failure.
