# Perf phase 2, the intermediate items (perf-c, Opus)

- **Date:** 2026-12-01, 04:15–06:30.
- **Branch:** `perf-c` from `perf` (`f970cc4`).
- **Machines:** this Mac (macOS 27.3, Release builds, scratch stores) and the iPhone 17 Simulator (iOS 27.3, Release).
- **Method:** in-app benches, base and fix alternated (three rounds unless noted), holding `bench`; ranges are min–max.
  - Vault numbers use the shared `-BitSeedPages 5000` seed: 5,074 pages, and today's agenda of 272 tasks.
- **Screen Time downtime** covered every Mac number, so they compare base and fix fairly but aren't foreground values.
  The screen was still locked at 06:23, so phase 1's absolute Mac baselines were **not** rerun (see "Not done").

## Commits

| Commit | Item |
|---|---|
| `9a30408` | 1. Today's note in a big vault (iPhone #1, and the Mac footer) |
| `f15414a` | 2. The first page after launch (iPhone #5) |
| `7bfb7f5` | 3. Search, what's left (iPhone #6, Mac #4) |
| `ca155d5` | 4. Sort keys (Mac #13) |
| — | 5. Typing in a journal day (Mac #8): no longer reproduces, no change |
| `f3a871b` | 6. The Worker reads lazily (Mac #11) |

Both apps build at every commit (Mac Release; iOS Release for the Simulator). BitKit's 93 tests pass at HEAD.

## 1. Today's note in a big vault

**Cause (Mac trace of the launch to today).**

- 73 % of the main thread was `PageFooterView.fittingHeight`: one Auto Layout solve over about 270 agenda rows of
  nested stacks, 2.9 s.
- The agenda's fetch itself was about 5 ms, the SQL under 1 ms.
- On the iPhone, the same footer was built inside the synchronous first fetch, before the page's first frame.

**Changes.**

- **Async agenda.** The footer's agenda observation starts asynchronously (`Store.observe(…, immediately: false)`, GRDB's
  `.mainActor` scheduler). The page draws first, and the agenda follows a moment later, below the text.
- **Frame layout.** Both footers lay out their rows by frame, each row measured on its own (`FooterColumn`).
  - It has the stack API the footers used: `addArrangedSubview`, `setCustomSpacing(_:after:)`, `arrangedSubviews`.
  - The Mac places rows by their alignment rects, as `NSStackView` does: a separator spans the width, and wrapping
    labels wrap at the column's width (`preferredMaxLayoutWidth`), so the `<= stack.widthAnchor` constraints went.
- **iPhone height cache.** The iPhone footer caches its height per content and width, as the Mac's already did.

| | Before | After |
|---|---|---|
| Mac, launch on the vault to the window | 2.06–2.40 s | **1.18–1.26 s** |
| Mac, launch to the first editor frame | 2.35–2.56 s | **1.62–1.67 s** |
| Mac, the 200-backlink hub, open to footer (2 rounds) | 232–235 ms | **165–169 ms** |
| iPhone, today's note, first open: viewDidLoad / first frame | 138–220 / 672–905 ms | **41–59 / 350–364 ms** |
| iPhone, today's note, second open: first frame | 555–558 ms | **272–301 ms** |
| iPhone, cold launch to today | 2.34–2.37 s | **2.00–2.01 s** |

- **What remains.** About 1 s of main-thread work on the Mac right after the window appears, all of it the 270
  rows: about 0.5 s building stock buttons (`NSButton` checkboxes) and 0.45 s laying them out (trace). The agenda has
  no cap.
- **Looks the same.** Footers are pixel-identical before and after:
  - Mac: today's agenda and a page's backlinks, in-app snapshots;
  - iPhone: the same two, in Simulator screenshots.
- **For the lead merging `parity`.** `parity`'s subpage list in the Mac footer should merge as is: it can keep calling
  `stack.addArrangedSubview` and `stack.setCustomSpacing`.
  - `stack` is now a `FooterColumn`, not an `NSStackView`.
  - Rows don't need width constraints to the stack.
  - NSStackView-only calls (`insertArrangedSubview`, `orientation`, gravity) don't exist on it.

## 2. The first page after launch

**What the idle prewarm now does.** After the text view and the bar, it runs one step per idle run-loop turn:

- the page you're likeliest to open (the last recent one, else today's), decoded and observed as a page's session
  does, then let go;
- a footer with two of today's tasks and the page's backlinks, laid out off screen;
- an activity like an open page's, never made current, plus the place lookup's first type casts.

Nothing shows and nothing is written.

The trace also showed that `PlaceActivity`'s log line described the activity's info on every place change, even with
logging off (about 3 ms a change). It's now made only when logging.

| Simulator, 4 rounds | Before (item 1) | After |
|---|---|---|
| First editor of the process, sample page: first frame | 215–253 ms | **228–232 ms** |
| The same, the 20k-word page | 326–337 ms | **229–319 ms** |
| Second editor (unchanged) | 124–163 ms | 137–168 ms |
| Cold launch to the Library | 1.34–1.40 s | 1.35–1.41 s (unchanged) |

- **A small win.** A trace of the first open shows what's left is UIKit's own first time:
  - the first navigation push and its bar's glass items;
  - Swift's first conformance lookups;
  - `NSUserActivity.becomeCurrent`'s one-time setup.
- **Why the prewarm stops there.** Warming those means pushing a real editor or making an activity current, which
  would show or change something.

## 3. Search, what's left

**`PageFeed`.** One `observeSummaries` that the whole app shares, with its tree built once per change.

- The Library (iPhone) and the sidebar (Mac) subscribe to it.
- The iPhone search and Open Quickly take its tree when they open.
- The `[[` completion reads it per keystroke, instead of fetching every summary and building a tree. Location labels
  are as before: the current page's subpages read as top level.

**`PageSearch.Runner`.** Title matches are computed on the main thread at once, `Store.search` runs detached, and only
the latest query's results arrive.

- **Grace.** The title matches show on their own only if the full results take longer than a frame (16 ms). Without
  this, every key drew twice.
- **"No Results"** waits for the full results.
- **Selection.** Open Quickly keeps the row you moved to when the full-text hits land.
- **Benches.** The search benches now also time until all results show.

| 5,000 pages | Before | After |
|---|---|---|
| iPhone: activating search, call / to frame | 24–77 / 86–191 ms | **3.2–3.5 / 62–71 ms** |
| iPhone: main thread per query (Latin, Korean, no spaces, 초성) | 15–35 ms | **3.4–5.8 ms** |
| iPhone: main thread per query, `#tag` | 23–26 ms | **14 ms** |
| iPhone: all results shown | 15–35 ms (all on the main thread) | 15–36 ms |
| Mac Open Quickly: opening | 30–32 ms | **9–10 ms** |
| Mac Open Quickly: worst keystroke, main thread (lantern, 등불, ㄷㅂ) | 24–34 ms | **4–5 ms** |
| Mac Open Quickly: worst keystroke, main thread (`#travel`) | 30 ms | **20 ms** |
| Mac Open Quickly: all results shown after a key | 22–34 ms (key blocked) | 27–55 ms |

- **The trade on the Mac.** Typing never waits now, but full-text hits land 5–20 ms later than before: they wait for a
  thread hop and a second pass through the window's display.
- **`#tag` still costs main-thread time.** It lists every tag (`allTags`) on the main thread.
- **Looks the same.** Pixel-identical before and after:
  - Open Quickly and the `[[` completion (Mac snapshots);
  - the Library search (iPhone);
  - the sidebar's tree self-check (`-BitShow sidebartree`), with the same output.

## 4. Sort keys

- **Appends.** `FractionalIndex.between(a, nil)` keeps `a`'s leading `z`s and steps its next digits: 1 digit with no
  `z`s, then 2, 3 and 4 as the `z`s grow. Before, it halved the room left.
  - 5,000 appends: **834 → 5 characters**. 20,000 appends: 7.
- **`midpoint`** is a loop. It recursed per character and copied arrays, overflowing the stack near 2,700 siblings in
  Debug.
- **Compatibility.**
  - Every key stays valid.
  - Old and new builds each make a key strictly between any two, so their keys interleave.
  - The Worker's copy (`markdown.ts`) agrees with Swift on 15,000 random cases.
  - The Worker refuses keys over 200 characters, which long lists used to reach.
- **Tests.** `FractionalIndexTests`:
  - 20,000 appends stay ordered and short;
  - random inserts, appends and moves, each key made by this build or the old one, always land between their
    neighbors.

  Without the fix the suite crashes (SIGBUS in the old recursion).
- **Fuzz.** `PeerFuzzTests`, seeds 1–2,000, `BIT_FUZZ_MAX_MB=1500`: passes with peers (917 s) and without (861 s).
- **Prepending still halves.** Repeatedly moving a page to the top still grows keys one character per ~6 moves. That
  path is rare, and it wasn't asked for.

## 5. Typing in a journal day: no longer reproduces

`-BitBench typingjournal` on a 366-day journal:

| Build | After-save main-thread stall | Latin keystrokes |
|---|---|---|
| `perf` base (`f970cc4`) | 2.7–2.9 ms | p95 2.1–2.2 ms |
| Item 1 | 2.7–4.1 ms | p95 2.1–2.6 ms |
| Item 3 | 2.7–4.5 ms | p95 2.1 ms |

- **Phase 1's numbers.** It measured 38–43 ms and p95 up to 25 ms at `efe0a62`, before perf-a's `b02ba93`.
  `b02ba93` stopped the Tasks and agenda observations decoding every collection row on each commit. That's the likely
  fix, but this wasn't bisected.
- **No profile.** A stall of about 3 ms wasn't worth one.
- **Not the commit fan-out.** It isn't Mac item 1 (writes waiting for every live query's refetch) either.

## 6. The Worker reads lazily

`PageTable` replaces the map that every call filled with every page (fields and clocks parsed) before a tool ran:

- **One page by id:** one indexed read.
- **A parent's children:** one query (`json_extract` of `parentId`).
- **Every page:** only when a tool goes through them all (search, `list_tags`, title and alias lookups).
- **Clocks** are parsed only when read (a write, or a page's `updated`).
- **This call's writes** win over the stored rows.

| `wrangler dev`, 5,000 pages, median of 20 (12 for writes) | Before | After |
|---|---|---|
| `read_page` | 27–28 ms | **4.4 ms** |
| `append_daily` | 27–28 ms | **4.9 ms** |
| `create_page` | 28–31 ms | **11.5 ms** |
| `list_tree` | 28–31 ms | **16–17 ms** |
| `search` | 48–51 ms | 43–45 ms |
| `list_tags` | 50–52 ms | 44–45 ms |
| `health` | 3.6 ms | 3.6 ms |

- **Seeding.** The vault was filled by pushing the seeded store's 5,088 outbox ops through the sync WebSocket with a
  `DEV_AUTH` device.
- **Tests.**
  - `test/agent-api.mjs` (79 checks) and `test/sync-fold.mjs` (17) pass on a fresh vault.
  - `AgentRemoteTests` fails at `perf` too, the same way with the base Worker on a fresh vault: the agent's
    `update_page` gets 409 at `AgentRemoteTests.swift:94`. Not caused by this branch; see perf-c-5.
- **Not deployed.**

## Proposed decisions

- **perf-c-1.** Cap the Due today agenda like the backlinks: 30 rows and "N more in Tasks". 270 rows still cost
  about 1 s of main thread after the Mac window appears (the iPhone's share after the first frame wasn't measured).
  This is a product call for the owner.
- **perf-c-2.** Leave the agenda query as it is. The brief asked for it to select only the task fields, but it
  measured 5 ms of a 3.9 s launch (the SQL under 1 ms). The cost was the footer.
- **perf-c-3.** Keep the search's full-text hits off the main thread, even though they land 5–20 ms later on the
  Mac's Open Quickly, because typing never waits. Next steps if wanted: `allTags` off the main thread for `#` queries,
  and a cheaper redraw of the panel.
- **perf-c-4.** Repeated prepends (moving pages to the top) could step down like appends step up. Not done: rare, and
  not asked for.
- **perf-c-5.** `AgentRemoteTests.remoteAgentWriteAppliedOnceOnTwoDevices` fails at `perf` (409 from `update_page`
  after a clock-ahead device's edit). It needs a look by whoever owns M9's body lineage, before the next deploy.

## Not done

- **Mac baselines.** Rerunning phase 1's absolute baselines: the screen was locked (Screen Time downtime) at 06:23.
- **Mac item 5.** Nothing to fix (above).

## Process notes

- **Profiling launch-time traces.** Use the app's own binary through `/usr/bin/env`. `xctrace record --launch --
  …/bit.app/Contents/MacOS/bit` resolved the bundle to `/Applications/bit.app`. The first two launch traces were of
  that installed binary, running on my scratch store (`-BitDatabase`); the owner's running app (pid 45777) was never
  touched. Every number above is from this branch's builds, and the trace's binary path was checked from then on.
- **Lock overlaps.**
  - At about 04:37, a short BitKit test compile of mine overlapped `parity`'s `bench`. It failed fast.
  - At 05:26, my item 3 build started while `sweep` held `build`. Both builds finished.
  - Every later claim went through a wait-for-locks script.
- **Cleanup.** Scratch stores, traces, copied apps and `wrangler dev` state are deleted, the Simulator is shut down,
  and no locks are held.
