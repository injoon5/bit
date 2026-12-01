# asks: the owner's approved changes, and one save-path fix (Opus)

- **Date:** 2026-12-01, 15:39 to 17:55.
- **Branch:** `asks` from `perf` (`f73a225`).
- **Machines:** this Mac (macOS 27.3, Release builds, scratch stores) and the iPhone 17 Simulator (iOS 27.3, Release).

## Commits

| Commit | Item |
|---|---|
| `abef842` | 0. Open Quickly never saves a search by accident |
| `47b5414` | 1. Due today: 30 rows, then "N more in Tasks" |
| `2a20ef8` | 2. An agent's rapid edits make one version (BitKit and the Worker) |
| `988e6b0` | 1's benches: the frame that draws today's agenda |
| `0fc6995` | 3. Every partial-height iPhone sheet is solid |
| `5e00777` | 4. A save's own echo can't take typed text back |
| `1ac4256` | 3's proof: `-BitShow sheet:<name>`, and 26 screenshots in `research/perf/asks/` |

**Verification**

- Both apps build at every commit (Mac Release, and iOS Release for the Simulator), each commit checked out and built.
- BitKit's 98 tests pass. Two are new, and each fails without its fix (shown by reverting the rule):
  - `AgentTests.agentBurstKeepsOneRevision`;
  - `SaveEchoTests.anEarlierSaveComingBackIsOurs`.
- The Worker, against `wrangler dev` on a scratch state directory:
  - `agent-api.mjs` passes 82 checks. Its new burst check fails without the change.
  - `sync-fold.mjs` passes 18 checks.
  - `AgentRemoteTests` passes 2 of 2, one of them new.
  - `remoteAgentWriteAppliedOnceOnTwoDevices` passes now, so perf-c-5 no longer reproduces at this head.
- The convergence fuzz (`PeerFuzzTests`, seeds 1–2,000, with peers, `BIT_FUZZ_MAX_MB=1500`) passes in 937 s. fable-2 took 914 s, alongside other work.

## 0. Open Quickly saved searches by accident

**Cause.**

- Save Search was always the last row, and row 0 was selected by default.
- A query with no match yet listed only Save Search, so Return saved it.
- Since `7bfb7f5`, the full-text hits arrive after the title matches, so even a query that will match had that moment.

**Change** (`QuickOpenController.show`).

- The first page or tag row is selected, never Save Search. With no match, nothing is selected and Return beeps.
- Save Search runs only from ⌘S, a click on its row, or an arrow key onto it. From no selection, ↑ goes to the last row and ↓ to the first.
- A row you moved to stays selected when the full-text hits arrive (unchanged).

**Proof.** `-BitShow quicksave` (Mac, scratch store) logged:

```
no match: selected none of 1
no match, return: saved searches 0 new, panel shown true
match "Typography": selected page:Typography of 2
match, return: opened "Typography", saved searches 0 new
up: selected save of 1
save row, return: saved searches 1 new
PASS
```

**iPhone.** It doesn't have the trap, so nothing changed there:

- Save Search runs only from a tap on its row.
- The Library's search doesn't act on the keyboard's Search key.
- The tap opens a name prompt, and the search is saved only when you confirm it.

## 1. Today's agenda: 30 rows, then "N more in Tasks" (perf-c-1)

**The rule** (`PageFooterModel.Content`, shared):

- `agendaRows = 30`;
- `agendaShown`, the first 30 tasks;
- `agendaMore`, the text "N more in Tasks", or nil when every task is listed.

**The header** still counts every task ("2 of 272").

**The footers** only render the rule:

- The Mac shows a borderless button in the system font, in the secondary label color.
- The iPhone shows a plain button with the agenda rows' insets, in the secondary label color.
- On both, it opens Tasks. On the Mac, ⌥ opens it in the other pane, as the footer's other links do.

**Backlinks** cap at 30 with no row after them; the header carries their count. The agenda keeps that cap and that header, and adds the one quiet row the brief asked for.

**Numbers.** Measured on perf-c's vault: `-BitSeedPages 5000`, 5,074 pages, 272 tasks due today or overdue.

- **Method.** Release builds of this head, with and without the cap (`agendaRows = Int.max`), alternated three rounds, holding `bench`.
- **The Mac:** `-BitBench launch`, launched from the terminal on the scratch vault.
- **The iPhone:** `-BitBench editoropen -BitPage today` on the Simulator, on a copy of the same vault.
- **The new mark.** "Agenda drawn" (`toAgendaFrameMs`, `988e6b0`) is the first frame after today's agenda reaches the footer.

| | No cap | 30 rows |
|---|---|---|
| Mac, launch to the window | 1.15–1.16 s (cold first run 2.07 s) | **0.60–0.63 s** |
| Mac, launch to the first editor frame | 1.52–1.56 s | **0.79–0.82 s** |
| Mac, launch to the agenda drawn | 1.54–1.58 s | **0.81–0.84 s** |
| iPhone, today's note, first open: first frame / agenda drawn | 330–340 / 363–373 ms | **183–199 / 216–233 ms** |
| iPhone, today's note, second open: first frame / agenda drawn | 280–294 / 313–327 ms | **126–156 / 159–189 ms** |

On the Mac, the agenda arrives inside the bench's 10 settle frames, so the first editor frame already pays for it. Its rows were the whole of what perf-c measured after the window.

**Looks.** `research/perf/asks/agenda-more-iphone.png` and `agenda-more-mac.png` show "242 more in Tasks". The Mac's is drawn in-app, so stock checkboxes, and with them the task titles, are missing. On the iPhone, tapping the row opened Tasks (agent-device).

## 2. An agent's rapid edits make one version (Mac candidates #10, M8-12)

**Rule** (the same locally and on the Worker; stated in `Packages/BitKit/Tests/Fixtures/agent/RULES.md`):

- An agent's body change keeps no new revision when all three hold:
  - the page's newest revision is the same agent's;
  - it is under 10 minutes old;
  - nobody else changed the body since the agent last did.
- That revision already holds the body from before the burst, so Revert To undoes the whole burst.
- Any of these starts a new burst:
  - your edit, another device's, or a merge;
  - another agent;
  - a newer revision of another reason (a conflict's, a restore's);
  - 10 minutes after the burst's revision.

**Where.**

- **Locally:** `Store.commit` and `Store.continuesAgentBurst`.
  - "Nobody else changed the body" means the page's body clock is still the one this agent's last write left.
  - It is kept in memory (`AgentBodies`), because a local agent's HLC node is the device's own. A relaunch therefore starts a new burst.
- **On the Worker:** `Writer.setBody`.
  - The body clock's node is the agent's device (`agent-<name>`).
  - The newest revision comes from the snapshot (`AgentContext.newestRevision`). It is read only when the clock is the agent's.
  - Within one call, a page gets at most one revision.

**Numbers.** 100 local appends now keep one revision, where they kept 100.

**Tests.**

- **BitKit:** `agentBurstKeepsOneRevision`. 100 appends keep one revision. A human edit then starts a second; 10 minutes later a third; another agent a fourth. Four revision ops go out.
- **Worker:** `agent-api.mjs`. Append, replace and a merged body in a row keep one revision (with the body from before them). A device's edit pushed in between starts a second.
- **Remote:** `AgentRemoteTests.remoteAgentBurstKeepsOneRevision`. The same reaches a device as two revisions.

## 3. Every partial-height sheet on iPhone is solid

**One helper, in `Sheets.swift`:**

- **`makeSheetOpaque(_ color:)`.** It covers the sheet's view and its first screen's view.
  - The color is the one given, else that screen's own background (an inset list's grouped gray, a page's white), else white.
  - It is resolved for their traits and resolved again on a light/dark switch, as rend-a's version was.
- **`presentFitting`** is always opaque now; the `opaque:` argument is gone. It covers:
  - date pickers;
  - Go to Date;
  - Reschedule;
  - Aa;
  - the collection's Aa, which wasn't opaque before.
- **`presentSheet(_:detents:grabber:)`** replaces six copies of the same lines. It opens at half height with a grabber and can grow to large. It covers:
  - filters;
  - Add Property and Reorder Properties;
  - page links;
  - revisions;
  - the table editor;
  - Reorder Views;
  - Icon & Color, which still has no grabber;
  - PDF export, at large only, which stays opaque while it is pulled down.
- **Settings** now uses `makeSheetOpaque(.systemGroupedBackground)` too.

**Proof.** 26 screenshots in `research/perf/asks/`, light and dark, iPhone 17 Simulator.

- The fitting and medium sheets: `date`, `aa`, `icon`, `pagelink-medium`, `revision`, `table`, `views`, `settings`, `filters`, `addproperty`, `propreorder`.
- `pdf` (large only).
- `pagelink-large`: its search field opens it at large, as before.

Every one is opaque.

## 4. A save's own echo can't take typed text back (fable-2-2)

**Change.** `SaveEchoes` in BitKit (`Merge/`) holds the session's state; `PageSession` on both platforms now uses it.

- It keeps the bodies saved and not yet seen again.
- An echo of any of them is ours, and the ones saved before it are done.
- A change made elsewhere still merges from the last saved body.
- At most 16 bodies are kept.

**Test.** `SaveEchoTests.anEarlierSaveComingBackIsOurs`:

- Two saves go out before the first echo arrives. The text never goes back.
- A later echo is skipped (the store sent only the newer value); still nothing changes.
- Another device renames the note, and the rename merges in.
- With the old rule (`body == lastSaved`), the text went back and four expectations fail.

**Known limit.** Suppose an echo never arrived (the store coalesced it) and a later change made elsewhere brings back exactly that body. Then that change is taken as ours until the next save. It needs another device to restore, byte for byte, a body this one saved moments ago.

## Decisions for PLAN

- **asks-1.** Open Quickly's Save Search is never selected by default. Return saves only after you click it or arrow onto it; ⌘S still saves. With no match, Return beeps.
- **asks-2.** Due today lists 30 tasks, then one quiet "N more in Tasks" row that opens Tasks; the header counts all of them. The rule lives in `PageFooterModel`.
- **asks-3** (changes M8-12). An agent's burst of body changes keeps one revision:
  - The burst is the same agent, with no one else's change to the body in between, within 10 minutes of the burst's revision.
  - That revision holds the body from before the burst.
  - Local and remote agents follow the same rule (`RULES.md`). Locally, a relaunch starts a new burst.
- **asks-4.** Every iPhone sheet that can sit at a partial height is opaque. It uses its own background, resolved for its traits, through one helper (`makeSheetOpaque`, `presentSheet`, `presentFitting`). This replaces rend-a-1 (opaque only for Settings and Aa).

## Proposed decisions

- **asks-p1.** The agenda's "N more in Tasks" opens Tasks as it is, not filtered to today. Tasks groups by Overdue, Today, Upcoming and No Date, so the rest of the agenda is at its top.
- **asks-p2.** The page-link sheet focuses its search field on open, so it always opens at large. That is how it was; it is opaque at both heights.

## Process notes

- **Lock overlaps.**
  - The lead allowed my builds alongside soak's single-core fuzz.
  - Once, at about 16:05, my `AgentRemoteTests` run (a small test build) also overlapped `design`'s build line. Free memory stayed at 73 %.
  - After that I waited for `design`'s line to clear before each job.
- **Cleanup.**
  - Scratch stores, the `wrangler dev` state and the Simulator's scratch store are deleted.
  - The Simulator is shut down, and `wrangler dev` is stopped.
