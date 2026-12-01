# Sweep: results

Branch `sweep` from `perf` (f89c3b1). Three parts: the parity leftovers (code), the screenshot sweep for Fable's
design review ([shots.md](shots.md), [shots/](shots/)), and the second pass over the screens the rendering audit only
searched ([second-pass.md](second-pass.md), not fixed).

## Part 1: parity leftovers (one commit each, both apps build at each)

| # | Change | Shown by |
|---|---|---|
| 1 | One wording: **Mark as Done** for a task (the Mac said Check, or Complete for a repeating task), **Write on <day>** for a journal gap (the Mac said Write in) | `ios-tasks-menu-*`; Mac Tasks' right-click menu |
| 2 | Reschedule's rule in one place: `Apps/Shared/Reschedule.swift` (Today, Tomorrow, Next Week by Settings ▸ Journal's week start) and `Store.reschedule` (the move); the iPhone's own copy of the move (a regex over the line) is gone, and the Mac's Next Week now uses the same calendar | `ios-tasks-reschedule-*` |
| 3 | iPhone Find in a collection page or a journal day brings a match below the screen into view: a text view that doesn't scroll hands Find's `scrollRangeToVisible(_:inDocument:)` (and its own `scrollRangeToVisible`) to the list around it, placing the match in the middle of what the keyboard and its bar leave | `ios-collection-find-*` |
| 4 | iPhone ⋯ menus fit the screen. UIKit caps a bar button's menu at about 520 pt (eleven rows); the collection's ⋯ had about 22 rows and **the editor's ⋯ also ran over** (Revert To and Move to Trash were out of sight, `ios-page-menu-*` before). On both screens Pin, Move and Duplicate are one row of three (as Notes' ⋯), New Subpage and Icon & Color lead the content section, Export is one submenu (Markdown, Print, and CSV on a collection); the collection's view items are one View submenu (New View, Rename, Duplicate, Reorder, Turn into Page, Delete) and the row template sits in Properties. Context menus are unchanged | `ios-collection-menu-*`, `ios-page-menu-*` |

Also, for the sweep (launch-only, nothing else reads them): `-BitSeedElements YES` ("Markdown elements", every element on
one page), Mac `-BitWindowSize WxH` (the saved window frame is neither read nor written), `-BitCaretAfter` and
`-BitScrollFraction` without `-BitSnapshot`, a scratch launch no longer records Settings' last pane in your defaults, and
`-BitShow quickopen` keeps Open Quickly up while the app is in the background.

## Part 2: the screenshot sweep

200 shots in [shots/](shots/), indexed one per line in [shots.md](shots.md) (what each shows, how it was made).

- **iPhone (86)**: the iPhone 17 Simulator, 3x, light and dark: Library (and its ⋯, a row's menu, empty), search (and
  no results), page, page ⋯, Aa, properties, completion, link preview, share sheet, revisions, journal (and its
  calendar, empty), Today, Tasks (menu, Reschedule, empty), Trash, the four collection views, the collection ⋯, Find
  in a collection page, filters, Settings (two detents), image viewer, image loading, image selected, table sheet and
  in-place cell editing, and "Markdown elements" screen by screen with revealed heading, inline line and rule.
- **Mac (114)**: real windows through `tools/shot.sh`, never `-BitSnapshot`. Main screens at two widths (1180 and
  760 pt) in light and dark: page, Today, journal, Tasks, properties, the four collection views, "Markdown elements"
  top to bottom. Overlays and panels in light and dark: Aa, Icon & Color, Open Quickly (recents, a query, tags),
  completion, link preview, Revert To, filters, find bar, image menu, split view, subpages, Trash, a saved search, the
  row template, Print, empty Today/Tasks/journal, Settings' three panes, and the revealed state of inline styles, a
  heading, a nested quote, a callout, code, a table cell, display math and a date.
- **The Mac windows are all in their inactive state.** The screen was unlocked when the Mac shots began (07:27) but
  locked again soon after (loginwindow frontmost from about 08:00 on), and an app can't take focus then, so traffic
  lights, selections and controls are drawn as in a background window. Window content draws as usual. Retaking the
  Mac set while someone is at the Mac (about 15 minutes with the helper scripts) would give the active state.

## Part 3: the second pass

[second-pass.md](second-pass.md): 35 findings over the 15 searched screens (S-1 to S-35), marked [read], [likely],
[check] or [shot], in the audit's table form. Nothing in it is fixed except S-20 (the ⋯ menus, Part 1 item 4).

## Mac sideways scroll (asked by the lead)

**Not measured: the Mac was locked.** `-BitShow sideways` ran and logged its targets (the table at 874, 350 and the
embed at 874, 971; page y −70, both scrollers at x 0). `tools/swipe.swift` sent the table swipe but nothing moved
(a locked session doesn't deliver input to the app; no `BITCHECK sideways` line after it), and it refused the embed
swipe because another app's window (Dia) was topmost under that point. Two facts for whoever runs it unlocked: at a
1180 pt window the gallery embed's document is as wide as its clip (680 pt), so it has nothing to scroll sideways
there; use the narrow window or a wider embed to exercise it.

## Proposed decisions

| # | Decision | Why |
|---|---|---|
| sweep-1 | "Mark as Done" on both platforms, for one-off and repeating tasks; "Write on <day>" for a journal gap | The app's word for a finished task is Done (Status Done, the footer's Done), in Apple's "Mark as …" form (Mail, Reminders); a day is written *on* |
| sweep-2 | Reschedule's choices live in `Apps/Shared/Reschedule`; the move is `Store.reschedule` | untangle's rule: shared rules in BitKit or Apps/Shared, platforms only render |
| sweep-3 | A screen's ⋯ (editor, collection page) shows Pin, Move and Duplicate as one row of three, and folds exports into Export | UIKit caps the menu's height; Notes' ⋯ has its quick actions as one row; context menus (shorter, with a preview) keep the plain list |
| sweep-4 | A collection's view items are one View submenu titled by the current view; the row template sits in Properties | Fits the cap; the view's own actions read as the view's menu |
| sweep-5 | Find's match in a text inside a list lands in the middle of the space above the keyboard and its bar | The stock behavior for a scrolling text view; the find bar sits on the keyboard |

## Not done or partial

- **Final confirming build pending.** Every commit through 9ec2c6b built both apps. The last two code commits
  (5d65803, 34ea3d5) are the tree that built both apps at 10:08, minus three temporary `NSLog` lines; the soak run
  held `build` from 14:26 for about 2.7 hours, so they haven't been rebuilt since the log lines went. Build both
  before merging.
- Commit 8ffef8f's Find hand-off alone didn't scroll (the stock find uses `UITextSearching`'s call, and the keyboard
  guide had no frame); 9a931a2 and 5d65803 complete it. Squash the three if you like.
- The Mac sideways wobble check (above): needs the screen unlocked.
- Mac shots in the active window state (above).
- iPhone Find in a journal day: the fix is the same code path as the collection page (verified there, `ios-collection-find-*`),
  but a journal day's Find needs a hardware keyboard's ⌘F, which the Simulator session couldn't send; not shown.
- Not captured: link-copy and a few custom-drawn menus on the Mac (the right-click menus are stock `NSMenu`s and
  render only while open under a real click); the iPhone Add Property and Reorder sheets (shown in earlier milestone
  screenshots, `research/m5`).
- No board view exists to capture (table, list, gallery, calendar).
- At 10:08 my install landed on the Simulator after fable-2 had taken it over at 09:56 (I hadn't seen the takeover);
  I told Fable to reinstall before trusting checks after 10:08.
