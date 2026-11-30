# Parity inventory: what only one app has

Branch `parity` from `perf` (4ede018). Started from Fable's rendering audit, Appendix A, then read both apps:
every menu, context menu, toolbar item, sheet, setting, shortcut, launch hook and empty state; PLAN §15a–§15j;
and which `Apps/Shared`, BitKit and BitTextKit features only one app calls (a script over every public store
function and shared type: only `Store.duplicate` is called by one app alone).

Verdicts: **build** (a user would expect it on both), **idiom, keep** (it's how that platform does it),
**later, iPad** (it waits for a wider iPhone app). Rows Fable found "by search" are marked *confirmed* once I'd read
the code.

## Built in this batch

| Feature | Where it is | The other platform today | Verdict | Why |
|---|---|---|---|---|
| A page's subpages under its text, expandable, a quiet New Page row (M5-11) | iPhone `PageChildrenView.swift` | Mac: only in the sidebar | **build** | The owner's example. Mac: in the editor's document under the text, before the footer; hover, click, ⌘-click |
| Undo Move to Trash (Edit ▸ Undo, ⌘Z) | iPhone `PageUndo.swift` (shake, three fingers, ⌘Z) | Mac: none (*confirmed*: `MainWindowController.trash` just trashes) | **build** | Finder does it. `PageUndo` moves to `Apps/Shared`; both apps call it |
| Undo a page move | iPhone Library drag (`PageUndo.move`) | Mac: sidebar drag and File ▸ Move To can't be undone (*confirmed*) | **build** | The same shared rule; Finder undoes moves |
| Duplicate a page | Mac File ▸ Duplicate (⇧⌘S), sidebar menu | iPhone: none (*confirmed*: `Store.duplicate` only called by the Mac) | **build** | Page menu, page section, notes and collections as on the Mac |
| Reading time in the Aa counts | Mac: the corner count's third mode | iPhone Aa: characters and words only | **build** | One count model (`PageText.Stats.figures`) for both Aa's: characters, words, min read |
| The page's own menu on a collection page (Pin, New Subpage, Move, Icon, Duplicate, Share, Export, Print, Revert To, Move to Trash, Find in Page) | Mac: File menu works the same on a collection page | iPhone collection screen ⋯: views, properties, template, Share, CSV, Turn into Page only (*confirmed*) | **build** | `PageActions.menu` with the screen's own sections, as the editor does |
| Find in Page on a collection page's text | Mac: every text view has the find bar (*confirmed* `BitTextView+Mac.swift:68`) | iPhone: only the page editor (*confirmed*) | **build** | Part of the row above |
| Find in a journal day | Mac: the find bar in the focused day | iPhone: none | **build** (cheap) | The stock find interaction on each day's text: ⌘F on a hardware keyboard, the edit menu's Find |
| New row from an embed | Mac embed bar's New (`CollectionPane+Mac.swift`) | iPhone embed: title menu has Show View, Open, Remove (*confirmed*) | **build** | "New Page" in the title menu, the same rule as the collection screen (`CollectionQuery.newRowProps`) |
| New Task | iPhone Tasks + (today's note, a task line at its end) | Mac: none (*confirmed*) | **build** | File ▸ New Task and in Tasks' empty state; same result |
| Default font and width for pages without their own | Mac Settings ▸ General (`PageDefaults`) | iPhone: always SF Pro, Standard (*confirmed*: `PageDefaults` read only on the Mac) | **build** | The same SwiftUI section in the iPhone form; the editors read it |
| A saved search's rows: the page menu | iPhone (`PageActions` on its rows) | Mac: Open, Open in New Window only (*confirmed*) | **build** | The sidebar's page menu, for the row's page |

## Idiom, keep

| Feature | Where it is | The other platform | Verdict | Why |
|---|---|---|---|---|
| Menu bar, every command with a key | Mac `MainMenu.swift` | iPhone: page menu ⋯, touch and hold | idiom, keep | The platform's command surface |
| Split view, tabs, Open in New Window/Tab | Mac | none | idiom, keep (iPad later) | One screen on a phone |
| Word count in the corner (click cycles counts, reading time) | Mac | iPhone: counts in the Aa sheet (now with reading time) | idiom, keep | Corner real estate is a desktop thing; the counts themselves are on both |
| Focus Mode | Mac View ▸ Focus Mode | none | idiom, keep | The phone is already one column, chrome hides while typing |
| Link preview on hover | Mac `LinkPreview.swift` | iPhone touch and hold (`PageHost.wire` linkMenu) | idiom, keep | Same feature |
| Rename in place (Finder) | Mac sidebar | iPhone: the title line | idiom, keep | Title is the first line on both |
| Properties reorder by drag | Mac | iPhone Reorder sheet | idiom, keep | Same feature |
| Table structure in place (hover +, header menu) | Mac `TableView+Mac.swift` | iPhone table sheet | idiom, keep | Width |
| Calendar embed as month grid | Mac | iPhone: dated list | idiom, keep | Width |
| Heading markers in the margin | Mac | iPhone inline | idiom, keep | Width |
| Korean spelling marks | Mac system checker | iPhone draws its own | idiom, keep | Forced by the SDKs |
| Recent pages as cards | iPhone Library | Mac: Open Quickly lists recents first | idiom, keep | The sidebar is the Mac's home; recents are on both |
| Open to Library / Today | iPhone Library ⋯ | Mac: windows restore their page | idiom, keep | Window restoration is the Mac's answer |
| Swipe actions (Trash, Reschedule, Restore) | iPhone | Mac: the same in context menus | idiom, keep | Same features |
| Haptics, Home Screen quick actions, the formatting bar | iPhone | Mac: menus and shortcuts | idiom, keep | |
| Command-line tool, agent socket (Settings ▸ General) | Mac | none | idiom, keep | Agents use the Mac; iPhone has remote tokens |
| Debug ▸ Run Editor Benchmarks, `-BitShow` hooks | each app | | idiom, keep | Test entry points |
| Move to view left/right (`CollectionSupport.moveView`) | Mac | iPhone Reorder Views sheet | idiom, keep | Same feature |

## Later, iPad

| Feature | Where it is | The other platform | Verdict | Why |
|---|---|---|---|---|
| Sort, Group, Filter on an embed | Mac embed bar | iPhone: header sort; the collection screen is one tap away | later, iPad | Room on a phone; the screen has all of it |
| Column widths | Mac | iPhone | later, iPad | |
| Hardware-keyboard commands beyond the day keys, ⇧⌘D, ⌘F | Mac menus | iPhone: a few `UIKeyCommand`s | later, iPad | The iPad's menu bar is where they belong |

## Found, not features (for the lead)

- **"Copy Link"** means a markdown page link on the Mac and the share URL on iPhone: rend-a renames them (Fable's finding 25).
- **Wording**: Mac Tasks says "Check" / "Complete", iPhone "Mark as Done"; Mac's journal gap says "Write in <day>",
  iPhone's "Write on". Same features, different words; a one-line fix each once someone picks the words.
- **Reschedule** is written twice: `TaskReschedule.reschedule` (iPhone) and `Store.reschedule` (Mac), and the
  Today / Tomorrow / Next Week choices twice (`TaskReschedule.choices`, `TasksViewController.rescheduleDays`).
  Same behavior today; an untangle item, not parity.
