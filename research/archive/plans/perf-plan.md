# Optimization audit (after M9)

Branch `perf` from `m9`. The owner's ask: an optimization audit of text, collections and the rest, measured on scratch
data (benches and profiling), not by the owner using the app. Two Opus agents, Mac (`perf-a`) and iPhone (`perf-b`), each
measures first, profiles the slowest paths with Instruments (`xctrace record` with Time Profiler / Allocations / Hangs,
headless, on scratch stores), fixes what's worth it, and measures again. No behavior or format changes; no visual change
except the owner's to-dos below.

## Baseline first (both agents, before touching code)

Rerun every bench on the `perf` base and record it in `research/perf/baseline.md`, with new benches where something isn't
measured yet:

| Area | Existing bench | Add |
|---|---|---|
| Typing (Latin, Korean, structural) at 90 % of 20k words | `typing`, `ime`, `tools/bench-typing.sh` | typing in a journal day, in a page with a 500-row `bit-view` block, in a page with 48 images |
| Opening a page | `open` | cold launch to first editable frame (Mac and iPhone), opening a 20k-word page from the sidebar/Library, opening a page with 48 images |
| Scrolling | `scroll`, `pagescroll`, `imagescroll`, `journal` | first scroll of an image page (height changes: ~30 today), iPhone image page (7 ms p50, 12 % dropped today) |
| Collections (500 and 5,000 rows) | `collection` (table, list, gallery, calendar) | 5,000 rows; grouped and filtered; a cell edit's round trip (edit → store → refresh) |
| Search | none | Open Quickly / Library search on 5,000 pages (Latin, Korean, 초성, `#tag`), saved-search results refresh after an edit |
| Sync | engine tests | applying a 5,000-op backlog; a snapshot of 5,000 pages; peer exchange of 1,000 changed pages; memory |
| Store | none | 5,000-page vault: launch, tree observation after one edit, backlinks/mentions footer on a page with 200 backlinks |
| Agent API | none | `import` of 1,000 files (local), `search` on 5,000 pages (local and Worker on `wrangler dev`) |
| Memory and energy | none | resident memory after opening 50 pages; idle CPU wakeups with peers and sync running (Mac `powermetrics` is root-only: use `top -l` samples / Instruments Energy on the Simulator) |
| Size | app sizes | the Mac app's 64 MB (the CLI's own BitKit: link it dynamically or strip), Typst fonts |

## Known candidates (from M5 to M9 reports)

- An image restyles when its decoded thumbnail arrives: ~30 height changes on a page's first scroll (M7).
- Every agent body change keeps a synced revision: coalesce per agent per page (e.g. 10 minutes) without losing undo (M8).
- The Mac 500-row table drops 4 frames in a fast sweep (p99 7–10 ms since M4).
- The Mac gallery opens 500 rows in ~510 ms (cards built eagerly?), and **5,000 rows in ~10 s with 10 % of scroll frames dropped** (p99 17 ms; M8 and M9 alike, measured at the M9 close). The table opens 5,000 rows in ~0.5 s.
- The iPhone image page scrolls at 7 ms p50 with ~12 % of steps over 8.3 ms.
- The iPhone first editor open (~265–300 ms to first frame).
- The Worker reads the whole snapshot per agent call (M8).
- The Mac app's size (the CLI duplicates BitKit).
- An image fetched from a peer once stayed washed out under its placeholder until the page was reopened (M9 end to end; the shared image fade-in, seen only with a slow download).

## Fable on the critical items (the owner's direction)

Once both baselines and the first profiles are in, the lead hands the measurements, the traces' hot paths and the
candidate list to **Fable 5.2 (`claude-fable-5-2`, effort high)** and asks it for the most critical things: the problems
that matter most to how the apps feel, and how to fix them. Fable takes them on one at a time or in bulk, whichever it
judges better. It implements the hard ones itself and leaves the easy to intermediate ones to the Opus agents (perf-a,
perf-b). The memory rules hold: one heavy build or test at a time, and at most two agents running.

## Sync soak (the owner's "no weird behavior on local and web sync")

Rerun M9's convergence fuzz test with many more seeds (minutes, not seconds), and a long soak: the Simulator and two scratch
Mac apps on one `wrangler dev` vault, scripted random edits through the CLI/socket and the agent API for 30 minutes with
the server and peers cut and restored at random; at the end every store, the server snapshot and the revision lists agree,
and nothing was lost or duplicated.

## Seamless and easy (the owner's direction)

Alongside the numbers, each agent walks its platform's everyday flows on scratch data (first launch, sign-in, writing,
linking, a collection, journal, tasks, search, sharing, revert, agents, a second device near) and lists every moment of
friction: a prompt or dialog that could be avoided, a wait without a reason, a step that could be one fewer, a control
that's hard to find, a jump or flicker. Fix the small ones; list the rest with a proposal.

The owner's own to-dos (from the iPhone build, 2026-11-30), fixed in this pass with before/after screenshots:

1. **Nanum and New York at the same visual weight.** Korean (Nanum) next to Latin (New York) should read as one weight.
   Don't edit the font files: pick the weight per script, or adjust size or rendering settings, and compare mixed lines on
   both platforms in light and dark.
2. **Lock vertical scroll while a horizontal one runs** (tables, code blocks, galleries and other side-scrolling
   content), so the page doesn't wobble. Once a pan is clearly horizontal, the page stays put until the finger lifts.
   Do the same for the Mac trackpad if it wobbles there.
3. **iPhone Settings sheet and the Aa panel glass look wrong.** In dark mode at the medium detent, the grouped rows show
   as washed-out gray glass over the Library. Make both look like stock iOS 27 sheets (the system's own sheet
   background and grouped rows), and check them in light and dark at both detents.
4. **iPhone image viewer: swipe down doesn't dismiss.** It is stock Quick Look (`QLPreviewController`, presented
   `.fullScreen` from `openAttachment` in `Apps/iOS/PageHost.swift`, with a snapshot stand-in as its transition view).
   Make swipe down (and pinch in) dismiss it the native way, e.g. with the system zoom transition (`preferredTransition =
   .zoom`, interactive by default; the collection gallery already uses it), landing back on the image you opened.

## Rules

Fix only what measures (the owner's to-dos are the exception); each fix with its before/after numbers; never trade
correctness (tests stay green, new tests only for logic that changed); quiet machine for benches (the `bench` lock);
report in `research/perf/results.md`.
