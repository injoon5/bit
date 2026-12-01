# Design pass, iPhone half: results

Date: 2026-11-30. Branch `worktree-agent-af35b0a76500c9c6b` (from `m5` at 77124a6). Simulator: iPhone 17, iOS 27.3,
scratch stores only (`-BitDatabase` in the app's tmp). Read with [native.md](native.md) (TOP 30, Part B) and [wave.md](../archive/brainstorm/wave.md).
The Mac half and the shared SwiftUI Settings form belong to the other agent; here only how the iPhone presents Settings changed.

## Tally

| | Done | Partly | Skipped |
|---|---|---|---|
| TOP 30 iPhone items (11, 12, 13, 14, 16, 18, 19, 21, 23, 24, 30) | 8 | 2 (14, 24) | 1 (30) |
| Deferred items (haptics, keyboard, restoration, Aa detent, search hitch, first open) | 5 | 1 (search hitch) | 0 |
| Extra polish (wave.md candidates, menus, sheets, copy) | 9 | | 3 |

## TOP 30 items

| # | Item | Status | What landed |
|---|---|---|---|
| 11 | Name every undo step, scroll to what undo changed | **Done** (iPhone) | Text steps are named: Bold, Italic, Code, Link, Task, Heading, Indent, Outdent, Toggle Task (checkbox tap), New Task, Insert Photo(s) / File(s) / Collection View, plus the existing Edit Table and Delete Table. After Undo or Redo the text view scrolls the selection into view (`BitTextView` watches its undo manager). Page steps are named too: Undo Move to Trash, Undo Move Page. Checked by `-BitShow undo` (logs “Undo Bold”, “Undo New Task”, and that Undo takes the task line out again). |
| 12 | Trash through UndoManager, not the Undo/OK sheet | **Done** | `PageUndo`: Trash (Library swipe, collection row swipe, every Move to Trash in a page menu) and moves (Library drag, Move…) register named steps; Redo works too. They live on their own undo manager (`PageUndo.manager`), which the Library and a collection's rows answer with: the window's undo manager also holds text steps of pages already closed, which a shake in a list must never reach. The sheet is gone. |
| 13 | Reschedule (iPhone swipes and menus) | **Done** | Tasks rows: leading swipe Tomorrow (full swipe) and Next Week, trailing swipe Reschedule (a date sheet with Cancel and Done); the row's menu has Open, Mark as Done and a Reschedule submenu (Today, Tomorrow, Next Week, Pick Date…). `Apps/iOS/TaskReschedule.swift` is the store-level helper, kept in the iPhone app: a task line gets its first `@YYYY-MM-DD` replaced (a repeat rule after it stays), or ` @date` added at its end; a collection row gets the new value in the date column that dates it (as `datedRows` reads it). If the Mac half adds its own helper, fold the two into one `Store` method. |
| 14 | Tasks screen actions; daily note bar down to three items | **Partly** | Tasks has a trailing + (New Task: today's note opens with the caret on a new `- [ ] ` line, one undo step “New Task”). No “More” menu: Show Completed needs completed tasks from the store (the observation returns open ones only) and Sort/Group has nothing to choose yet. A daily note's ‹ › moved to the bottom toolbar (‹ Previous Day, Today, Next Day ›; Today hides on today), so every page has the same two trailing items (Aa, ⋯). |
| 16 | Hardware keyboard; hide the bar with a keyboard attached | **Done** | Text: ⌘B, ⌘I, ⌘K, ⇧⌘L. Anywhere (`RootNavigationController`, end of the responder chain): ⌘N New Page, ⌘T Today, ⇧⌘J Journal, ⇧⌘K Tasks, ⌘O Search Pages, ⌘, Settings; Esc closes the sheet on top (not one with unsaved input). Daily note: ⌥⌘[ / ⌥⌘] Previous / Next Day. Journal: ⇧⌘D Go to Date…. Same keys and titles as the Mac menus; every command has a discoverability title. With a hardware keyboard only the small shortcuts row is on screen (end frame under 120 pt): the formatting bar stays hidden (editor, journal, collection text). |
| 18 | Quick Look zoom and paging (iPhone) | **Done** | Quick Look shows every attachment of the page in order (swipe between them) and opens full screen, zooming out of the tapped image (a snapshot stand-in at `BitTextView.attachmentRect`, removed on dismiss). |
| 19 | 44 pt bar buttons, success/error haptics, tick effect, Copied | **Done** | Bar tools 44 pt (row 52 pt), suggestion pills and Create 44 pt. `Haptics`: one prepared generator each; tick on a task check (Tasks, Due today, the editor's checkbox) and a dropped page, success on Copy Link (Aa sheet and page menu), error on a refused move or a failed export. The Tasks box presses to 0.82 and springs back (`UIView.animate(springDuration: 0.3, bounce: 0.35)`, wave.md candidate 1, nothing under Reduce Motion). Copy Link already flipped to a checkmark; it now also taps. |
| 21 | One page menu everywhere; sectioned editor ⋯ | **Done** | `PageActions.menu` on Library rows and cards, the editor's ⋯, the subpage list, collection rows and tiles (now with the page preview), search results (with the preview). Sections: page (Open where the row isn't the page, Pin, New Subpage, Move…, Icon & Color…), what the screen adds (editor: Find in Page, Add Property, Turn into Collection), sharing (Share…, Export as Markdown, Copy Link when shared, editor: Print or Export…, Revert To), then Move to Trash. Tasks rows keep a task menu (below, decision 4). |
| 23 | Aa sheet keeps the page live; Done and Cancel audit | **Done** | The Aa sheet (editor and collection) is undimmed at its fitting height: font and width change on the page as you tap. Audit: Done is trailing and prominent everywhere (icon picker, Reorder Properties, Add Property's Add); Cancel leading only where there is something to cancel; the table editor and Add Property no longer drop typed input on a swipe down (`isModalInPresentation` once changed); Reschedule's date sheet has Cancel instead of Clear. |
| 24 | Search: Search Pages, recent searches, no-results, Return | **Partly** | Placeholder “Search Pages”; the stock search empty state (“No Results for “…””, “Check the spelling or try a new search.”); rows open with `performPrimaryAction` (Return, trackpad click) in the Library, the results and Tasks. Recent searches skipped: the empty field already lists recently opened pages, which is what a quick-open search is for. |
| 30 | `buildMenu(with:)` | **Skipped** | `UIMenuBuilder` only feeds the iPad menu bar and Command-hold panel; on iPhone the responder chain's key commands above are what work. Do it with iPad (best-in-class.md, “M9 iPad”). |

## Deferred items

| Item | Status | Notes |
|---|---|---|
| Haptics where they mean something | **Done** | Above (19). Pickers keep their selection feedback; plain buttons stay silent. |
| Hardware-keyboard shortcuts | **Done** | Above (16). |
| State restoration for collections, Tasks, Journal | **Done** | `stateRestorationActivity` stores a page id (editor or collection, which keeps its own view tab) or `journal` / `tasks`; ids only. Checked: Tasks open, Home, relaunch: Tasks comes back (`iphone-restored-tasks-light-after.png`). Only the top screen returns, not the stack under it (as before for pages). |
| Aa sheet detent | **Done** | Above (23). |
| Search dismiss hitch | **Partly** | New `-BitBench searchdismiss` (three dismisses, frames for 0.7 s). The Simulator shows no hitch before or after (max frame 16.7 to 28 ms, 0 or 1 dropped at 60 Hz), so the phone's hitch is not reproduced here. The bench did catch one regression of this pass: a Library that can become first responder costs ~8 ms inside `isActive = false` (closing the search hands it first responder), so the Library takes first responder only while a page step can be undone. Profile on the phone next time it's connected. |
| Editor's first open (~230 ms note) | **Done** | New `-BitBench editoropen`. The formatting bar was no longer most of it: the first `BitTextView` of the process (TextKit 2, fonts, the spelling checker) was. The editor now makes its bar on the first edit, and `EditorPrewarm` builds one text view and one bar off screen when the app is idle after launch (default run-loop mode, never during a scroll). First editor: `viewDidLoad` 97 to 99 ms → 29 to 41 ms; to first frame 198 to 199 ms → 133 to 139 ms. The journal's first layout drops too (148 to 158 → 108 to 111 ms). |

## Extra polish

- Tasks and the Due today footer no longer read a day twice (“Monday, November 16, Nov 16”): a task in a daily note says Journal, or only its date when it's due that day; an undated one still names its day.
- Share… in every page menu: the page as one `.md` file (a zip with subpages), plus its share link when it has one.
- Settings (shared SwiftUI form) opens at half height with a grabber; Done stays the confirmation action.
- A dragged Library row keeps a rounded shape (`dragPreviewParametersForItemAt`).
- Gallery cards open with the stock zoom transition, and the back swipe shrinks the page into its card (wave.md candidate 7).
- The subpage list's chevron turns with a critically damped spring (wave.md candidate 3; rows and the text's room for them change at once, so nothing under the caret moves).
- Collection row swipe says Trash (was Delete, with no undo) and is undoable.
- Export errors read “Couldn’t Export” / “Try again.” instead of a raw error.
- `-BitShow undo` self-check (page and text undo without gestures).
- Skipped: wave.md candidate 2 (the Due today box: the footer rebuilds its rows, so the box to spring is gone by then), candidate 6 (the calendar's `animated` flag was removed in the untangle), accepting image drops in the editor (best-in-class 15; not in this pass's list).

Nothing in the "must stay still" list moves: typing, the suggestion strip, keyboard actions, gap markers, place switching, the editor's own checkbox, sheets and pushes (stock).

## Benchmarks (Release, iPhone 17 Simulator, same machine, busy with the Mac agent's builds)

Before: 1227e84 (m5 plus the two new benches). After: da6ad08. Raw JSON in bench-iphone/ (removed in the repo cleanup; in git history) (`before-*`, `final-*`; `lazy-*` is the bar made lazily without the prewarm, `warm-*` with it).

| | Before | After |
|---|---|---|
| Editor, first of the process: viewDidLoad / first frame (3 runs) | 97–99 / 198–199 ms (one cold run 274 / 450) | **29–41 / 133–139 ms** |
| Editor, second open: viewDidLoad / first frame | 21–25 / 93–102 ms | 16–20 / 51–94 ms |
| Editor, first focus to frame (keyboard up, mostly the system's) | 295–299 ms | 275–315 ms |
| Search dismiss: deactivate call / max frame / dropped (6 dismisses) | 1.7–4.9 ms / 16.7–28.2 ms / 0–1 | 1.3–5.9 ms / 16.7–26.8 ms / 0–1 |
| Journal, 366 days: first layout / first frame | 148–158 / 205 ms | **108–111 / 160–173 ms** |
| Journal step work p50 / p99, steps over 8.3 ms (of 6,196) | 0.17 / 5.95–6.11 ms, 0–4 | 0.17 / 5.92–6.40 ms, 1–5 |
| Journal display-link sweep, dropped | 62–64 | 62–68 |
| 500-row collection open: table / list / gallery | 258–460 / 166–171 / 134–161 ms | 223–394 / 155–170 / 149–169 ms |
| Collection text-height relayout | 1.2–4.4 ms | 1.3–5.5 ms |

No regression beyond run-to-run noise (the machine was building the Mac half in parallel; the table's first run includes seeding).
Typing is unchanged by design (no work added per keystroke; key commands are built only when a key is pressed).

## Screenshots

In [screenshots/](screenshots/), 1206 × 2622, `-before` from 1227e84's Debug build, `-after` from 6ecd358–4a868e0:

- Library, a page, Journal, Tasks, a collection (Bookshelf), search, the Aa sheet, Settings: `iphone-{library,page,journal,tasks,collection,search,aa,settings}-{light,dark}-{before,after}.png`
- After only: `iphone-search-empty-light-after.png` (no results), `iphone-tasks-menu-light-after.png` (Open, Mark as Done, Reschedule),
  `iphone-daily-light-after.png` (day stepper in the toolbar, Due today without the repeated day), `iphone-keyboardbar-dark-after.png`
  (44 pt tools), `iphone-restored-tasks-light-after.png` (state restoration).

## Proposed decisions (for PLAN §15f)

1. **Undo, not confirm, for page actions on iPhone**: Trash and Move are named undo steps (shake, three fingers, ⌘Z) on a page-only undo manager; no sheet after a swipe. The Trash place still keeps pages 30 days.
2. **A daily note's day stepper lives in the bottom toolbar** (‹ Previous Day, Today, Next Day ›), so the navigation bar keeps the same two items (Aa, ⋯) on every page. Open question: the owner's own redesign of day stepping (PLAN §16, M1 follow-ups) may replace it.
3. **Reschedule** offers Today, Tomorrow, Next Week (the first day of next week, as Settings set the week) and Pick Date; it rewrites the line's first `@date` (adding one if none) or the row's dating column. It isn't an undo step yet (the next pass can register the old date).
4. **Tasks rows have a task menu, not the page menu** (Open, Mark as Done, Reschedule): Move to Trash on a task would trash its whole page, often a daily note.
5. **New Task** in Tasks writes the new line in today's note (the editor opens there); an abandoned empty `- [ ] ` line stays, as if typed.
6. **A daily note's task names Journal** (or only its date when due that day) in Tasks and Due today.
7. **The Aa sheet is undimmed at its fitting height**: iOS 27 then draws it as glass over the page, which stays live. If the blur behind the controls reads too busy, dimming it again is one line.
8. **Settings opens at half height** with a grabber (presentation only; the form is the Mac agent's).
9. **iPhone keyboard shortcuts copy the Mac's keys and titles** (list under 16); the formatting bar hides while a hardware keyboard is attached.
10. **Prewarm the editor at idle after launch** (one text view and one bar, made and dropped): about 60 ms off the first page open for a few ms of idle work.
11. **Quick Look is full screen and pages through all of a page's attachments.**
12. **Share… sends Markdown** (one `.md`, a zip with subpages) plus the share link when there is one; Export as Markdown stays.
13. **No `buildMenu` on iPhone** until iPad work: key commands through the responder chain.

## Risks

- **Gestures not driven on the Simulator**: shake and three-finger undo aren't available to the automation (a three-finger tap did nothing); `-BitShow undo` checks the same undo manager and names directly. Try a shake once on the phone.
- **Text undo names** rely on UIKit grouping the `replace` and the name in one event; checked for Bold and New Task, not for every command.
- **Quick Look's zoom** uses a snapshot of the image as its source view; on the Simulator Quick Look's remote view renders blank in recordings, so the zoom was checked by its frame only.
- **Hardware keyboard detection** uses the keyboard's end frame (under 120 pt on screen); not tried with a real keyboard on a phone.
- **The Aa sheet's glass** (decision 7) changes its look in both appearances; see the `aa` screenshots.
- **Commit ad04629 doesn't build alone** (the editor calls `startTaskAtEnd`, added in f81e741); every later commit builds. Squash them if a bisectable history matters.
- **Shared files touched**: `Packages/BitTextKit/Sources/BitTextKit/BitTextView+iOS.swift` only (iOS-only); nothing in `Apps/Shared`. The Mac half may also edit `BitTextView+Shared.swift` for undo names; there is no overlap with this branch.
- The Simulator display link runs at 60 Hz, so frame numbers are a floor for the phone's 120 Hz.
