# M5 results (the daily driver), 2026-11-30

Machine: macOS 27.3, Xcode 27.3 beta 2, Swift 6.4.4, iPhone 17 Simulator (iOS 27.3), your iPhone 17.
Branch `m5` (from `m4`), 40 commits, merged from `m5-a` (iPhone, Opus) and `m5-b` (Mac + UX pass, Opus).
Decisions M5-1…M5-17 are in PLAN §15f. Screenshots: [screenshots/](screenshots/).
Mac screenshots are drawn by the app itself (`-BitSnapshot`), because Screen Time shields bit's window
from screen capture. That path leaves out stock controls (checkboxes, the view switcher, New, month buttons).

## How to rerun

```sh
xcodegen && (cd Packages/BitKit && swift test)          # 38 tests
bit -BitDatabase /tmp/x.sqlite -BitSeed YES -BitSeedJournal 365 -BitBackground YES -BitPage journal   # or tasks
bit -BitDatabase /tmp/j.sqlite -BitSeed YES -BitSeedJournal 365 -BitBench journal -BitQuitAfterBench YES
bit -BitDatabase /tmp/c.sqlite -BitSeed YES -BitSeedCollection 500 -BitBench collection -BitCollectionKind calendar -BitQuitAfterBench YES
bit … -BitSnapshot /tmp/out.png -BitQuitAfterSnapshot YES   # a screenshot drawn in-app
```

## Part 1: follow-ups

| Item | Result |
|---|---|
| Backups (M4-28) | **One exists**: `backup/2026-11-29.json.gz` (197 KB) in R2. Checked with a byte count only, nothing saved locally |
| UX pass (§20.6) | Done on both apps (Opus B). Cursors: arrow by default over anything laid on the text, I-beam only on text and fields, pointing hand on link titles (M5-14); a `-BitShow cursors` self-check found and fixed the blank toolbar, properties gutter and table header. Hit targets: whole table title cells, whole list rows, toolbar items across the bar's height, full property labels, a real button for a `bit-view` block's title, iPhone Add Property 30 pt. Photo skeletons: a static card with `photo` at the final size, one 0.2 s fade, no layout shift (M5-15). Due today uses square checkboxes on both apps, rows included |
| Best-in-class pass (§20.7) | Digest: [best-in-class.md](../archive/brainstorm/best-in-class.md). Applied: Home Screen quick actions (Today, New Page, Search); a Format submenu in the iPhone edit menu (Bold, Italic, Code, Link to Page, Heading, Task); share pages get `og:url`, `og:site_name`, `og:locale`, `theme-color`, `twitter:card`; the journal as one text view per day (the book's "not the whole book in one text view"). The rest is listed in the digest with milestones, and goes into the coming design pass |
| Reinstall on your iPhone | **Done**: M5 Release build on your iPhone 17, with a fresh free profile (expires **2026-12-07 01:52 KST**). The store migrates to v7 on first launch (property order column, task repeat rule) |
| Typing benchmark | Not quiet: your apps were running (load ~6: Shortcuts, the browser). Nothing of mine ran. See below |

## M5 features

**Journal stream (5-1, M5-3, M5-8).** Every day with writing, newest first, each editable where it is; today always there.
Skipped days become a quiet gap marker ("3 days", or "Sat, Nov 28"): a click/tap picks a day, which opens in place with the caret.
Go to Date (Mac toolbar and ⇧⌘D, iPhone nav bar). The days are no longer listed in the sidebar or the Library (your note).
[Mac](screenshots/mac-journal-light.png) ([dark](screenshots/mac-journal-dark.png)),
[iPhone](screenshots/iphone-journal-light.png) ([dark](screenshots/iphone-journal-dark.png)),
[iPhone gap marker](screenshots/iphone-journal-gap-light.png).

**Tasks (5-3, M5-2).** Overdue / Today / Upcoming / No Date: task lines and dated collection rows, the editor's square box, the source page,
the date in words (red when overdue), ↻ for repeating tasks. A checked item stays a moment, then leaves. Rows of a log (no way to mark done)
never go overdue. [Mac](screenshots/mac-tasks-light.png) ([dark](screenshots/mac-tasks-dark.png)), [iPhone](screenshots/iphone-tasks-light.png) ([dark](screenshots/iphone-tasks-dark.png)).

**Recurrence (5-4, M5-1).** Your syntax, unchanged: `- [ ] Water the plants @2026-12-01 every week` (also `every 2 weeks`, `every mon, thu`,
`every weekday`, `every month`, `every year`, and 매일, 매주, 격주, 매달, 매년). Checking writes the next date into the line and leaves it unchecked;
a task checked late steps past today. Same path in the editor, Due today and Tasks.

**Calendar view (2-3, M5-13).** A fourth view on every collection: six full weeks, rows as tinted chips by a date column, Show By when there
are several, a click on a day adds a row dated that day (Mac: double-click). [Mac](screenshots/mac-calendar-light.png)
([dark](screenshots/mac-calendar-dark.png), [in a page](screenshots/mac-calendar-bitview-light.png)), [iPhone](screenshots/iphone-calendar-dark.png) ([light](screenshots/iphone-calendar-light.png)).

**Properties (3-1, 3-2, M5-4, M5-5, M5-16).** Add Property suggests names used across your notes and presets their type; a select of the same
name offers the same options; loose pages keep your order (drag on the Mac, Reorder… on iPhone), synced as one field (**Worker deployed with your OK**).
[Mac reorder](screenshots/mac-properties-reorder-light.png), [Mac Add Property](screenshots/mac-properties-addproperty-light.png).

**Unlinked mentions (4-1, M5-6).** In the footer under backlinks, each with Link (writes `[[text|p:id]]`). Korean names may take a particle.
[iPhone](screenshots/iphone-subpages-dark.png).

**iPhone pages with subpages and collections (12-1, M5-11, M5-12, your calls).** Both screens are the page itself: its text editable at the top,
then the subpages as bit's dotted list (with New Page), or the view tabs (stock, they slide) and the rows. [Subpages](screenshots/iphone-subpages-light.png).

**Your mid-session notes.** Journal days out of the sidebar; gap markers; stock segmented control with its slide (both apps); calendar redesigned
for alignment (both apps); the empty band above embedded tables ([after](screenshots/mac-bitview-table-dark.png)); collections as the page on iPhone.

## M5 before / after

| | M4 | M5 |
|---|---|---|
| Journal | One day at a time, a month grid sheet | Every day in one scroll, gap markers, Go to Date |
| Tasks | Due today on today's note | A Tasks view (four groups) on both apps, plus Due today |
| Repeating tasks | — | `every week` and friends |
| Collections | Table, List, Gallery | + Calendar |
| Properties | Name order, names typed from scratch | Your order; names, types and options from the vault |
| Links | Backlinks | + Unlinked mentions with Link |
| iPhone page with subpages | A tree in the Library | The page, its subpages under the text |
| iPhone collection | Its own screen, text one tap away | The page itself, text editable above the rows |
| Cursors / targets | I-beam over overlays; small targets | Per-overlay cursors; whole rows and cells take clicks |

## Benchmarks

Mac, Release, the same machine as M4 (not quiet: load ~6 from your apps; nothing of mine running).

| | M4 | **M5** |
|---|---|---|
| Typing p50, Latin / Korean / structural (4 runs) | 2.8–3.4 / 2.4–2.8 / 3.1–3.5 busy | **3.0–3.1 / 2.5–2.8 / 3.1–3.6** busy |
| Scroll, long note: p99, dropped, height changes | 1.27 ms, 0 of 1,032, 0 | **1.01 ms, 0 of 1,032, 0** |
| Mac table, 500 rows: open, p50 / p99, dropped | 270–330 ms, 3.1 / 8.5–10.4, 2–4 | **279 ms, 3.1 / 10.1, 4 of 357** |
| Mac list / gallery, 500 rows: open | 150 / 540 ms | **138 / 509 ms** (0 dropped) |
| Mac calendar, 500 rows: open | — | **105 ms** |
| Fetching 500 rows on a change | 22 ms | **22–25 ms** |
| iPhone 500 rows: open (table / list / gallery) | 247 / 94 / 230 ms | **~80 / ~110 / ~90 ms** (the page's text now on the same screen; launched straight into it) |

The typing budget (p50 ≤ 3 ms) holds for Korean and is at the edge for Latin on a loaded machine (M2's quiet run was 2.7–2.8).

**A year of journal (366 days):**

| | Open | Scroll p50 / p99 | Dropped |
|---|---|---|---|
| Mac | **56 ms** to drawn | 1.6 / 5.2 ms per 40 pt step | **0 of 2,023** |
| iPhone (Simulator) | 153–175 ms to first layout, 200–240 ms to first frame | 0.19 / 6.5–6.9 ms per 24 pt step | ≤ 14 of 6,202 over 8.3 ms |

## App size

| | M4 | M5 |
|---|---|---|
| Mac app | 56 MB (binary 28.8 MB) | **56 MB** |
| iPhone app | 55–56 MB | **56 MB** |

## Risks

- **Typing at the 3 ms edge** for Latin on a busy machine; a quiet run still to do (needs your apps closed).
- **Mac 500-row table** still drops a few frames in a fast sweep (p99 ~10 ms, as in M4). The list, gallery and calendar don't.
- **iPhone editor's first open** pays ~230 ms to build the formatting bar's glass buttons (the journal now builds it on the first edit).
- **A photo from another device** takes its real shape once when it lands (M5-15): blobs don't sync their pixel size.
- **Screen Time** shields bit on this Mac, so Mac screenshots are drawn in-app and miss stock controls.
- **Your iPhone's profile** expires 2026-12-07 01:52 KST (free account, 7 days).
- The Mac legacy keychain, as before.

## Decisions (PLAN §15f)

M5-1 recurrence syntax as proposed; M5-2 Tasks rules (logs never overdue); M5-3 journal days; M5-4 synced property order; M5-5 registry;
M5-6 unlinked mentions; M5-7 calendar as a fourth view; M5-8 gap markers (your call); M5-9 Journal and Tasks as places in the Mac window;
M5-10 Mac footer checkboxes and mentions; M5-11 / M5-12 iPhone pages and collections are the page itself (your calls); M5-13 calendar layout;
M5-14 cursors; M5-15 photo skeletons; M5-16 iPhone reorder sheet; M5-17 iPhone journal details and per-day undo.

## Design changes and why

- **A page is one screen on iPhone** (with subpages or rows under its text), not a list that leads to the page: writing and browsing in one place, as on the Mac.
- **Gap markers instead of empty days**: a dense stream, with any day one click away.
- **Stock segmented controls, unforced** (both apps): the system's slide is the feedback.
- **Calendar like Calendar.app's month view**: six weeks so paging never changes the height; one column model so everything lines up.
- **Cursors per overlay**: the I-beam only means "you can type here".
- **Static skeletons** (your note: no shimmer): calm loading, no text jumps.

## Next

1. **Now (your queue):** an untangle pass on the codebase (Opus, the untangle-codebase skill); bit's branding and an Icon Composer icon (Fable);
   a design pass on both apps (Wave springs where they fit, the HIG, AppKit/UIKit usability, a Settings window with panes); then a public GitHub repo.
2. **M6, Collections 2** (PLAN §21): group by; richer filters (text, relative dates, numbers, All/Any); named views; row templates; a page-link
   property; editable embeds on iPhone; a Tags property merged with `#tags`; front matter import; saved searches.
3. Then M7 (editor and links) and M8 (the agent API).
