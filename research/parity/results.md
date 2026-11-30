# Parity: results

Branch `parity` from `perf` (4ede018). The inventory is [inventory.md](inventory.md): every one-platform feature
with its verdict. This file says what was built, what stays an idiom, and what's left.

## Built (one commit each, both apps build at each)

| # | Feature | New on | Shared rule | Shown by |
|---|---|---|---|---|
| parity-1 | A page's subpages under its text: the editor's bullet, counts, a disclosure button to open a row in place, a quiet New Page row; hover, click, ⌥-click to the other pane, right-click for the sidebar's page menu | Mac | `PageTree.subpages` (Apps/Shared), fed by the footer model's existing summaries observation, so a page open fetches pages once (iPhone drops its second observation) | `-BitShow subpages`, screenshots `mac-subpages-*` |
| parity-2 | Edit ▸ Undo for Move to Trash and page moves (sidebar drag, File ▸ Move To, a collection row's Move to Trash) | Mac | `PageUndo` moves to Apps/Shared; both apps register through it | `-BitShow trashundo` |
| parity-3 | Duplicate in the page menu (notes, collections; the copy opens) | iPhone | `Store.duplicate` | `ios-duplicate-*` (and it opened "Essays copy") |
| parity-4 | Reading time in the Aa counts | both Aa's | `PageText.Stats.figures` (BitKit): characters, words, min read | `mac-aa-counts-*`, `ios-aa-counts-*` |
| parity-5 | A collection page's ⋯ has the page's own menu (Pin, Move, Duplicate, Icon, Find in Page, Share, Export, Print, Revert To, Move to Trash); Find in a collection page's text and in a journal day | iPhone | `PageActions.menu`, one `PageActions.revertMenu` for the editor and the collection screen | `ios-collection-menu-light`, `ios-collection-find-light`, iPhone `-BitShow collectionfind` |
| parity-6 | New Page from an embed's title menu | iPhone | `CollectionQuery.newRowProps`, as the collection screen | `ios-embed-new-*` (the row opened, caret in its title) |
| parity-7 | File ▸ New Task, and New Task in Tasks' empty state | Mac | `EditCommands.taskAtEnd` (BitKit), used by both | `-BitShow newtask` |
| parity-8 | A saved search's rows have the page menu | Mac | the sidebar's page menu, opened for any page (`pageMenu(for:)`) | `-BitShow pagemenu` |
| parity-9 | Settings ▸ Pages: the default font and width | iPhone | `PageDefaults`, `PageDefaultsSection` | `ios-settings-pages-light`, `ios-default-font-light` (a page without its own font opened in New York with the default set) |

Checks logged on a `-BitSeed` scratch store:

```
BITCHECK parity: subpages On writing slowly, Craft, and the cost of whimsy, Why native still matters (1)
BITCHECK parity: expanded ..., Why native still matters (1),   Notes on AppKit
BITCHECK parity: trashed subpage On writing slowly: trashed=true undo=Undo Move to Trash rows=Craft..., Why native still matters (1)
BITCHECK parity: after undo: trashed=false redo=Redo Move to Trash rows=On writing slowly, Craft..., Why native still matters (1)
BITCHECK parity: trashed open page: trashed=true now=Tuesday, December 1 undo=Undo Move to Trash
BITCHECK parity: after undo: trashed=false
BITCHECK parity: new task: page=Tuesday, December 1 last line=- [ ]  caret=167/167 undo=Undo New Task
BITCHECK parity: subpage menu: [Open in New Tab, Open in New Window, Open in Split View, New Subpage, |, Rename…, Move To, Duplicate, Pin, Icon & Color…, Copy Link, Share, Export as Markdown…, |, Move to Trash]
BITCHECK collectionfind: Bookshelf: navigator visible true                      (iPhone)
```

The iPhone collection ⋯ is longer than the screen; its lower half (Duplicate, Find in Page, Turn into Page, Share,
Export as Markdown, CSV, Print or Export, Revert To, Move to Trash) was read from the accessibility tree, since a
scroll gesture closes the menu in the Simulator. iPhone subpages (now on the shared rule) look as before (the
`ios-duplicate-*` shots show the list behind the menu).

## Benches (Mac, the footer is on every page)

Release, base `4ede018` against this branch, three alternating runs each on fresh copies of one seeded store, holding
`bench` (no build running, display kept awake). Screen Time downtime was on, so the window was shielded, as in perf-a's
baseline; every number here is timer-driven, both sides under the same conditions.

| | Base | Parity |
|---|---|---|
| Long note opened as the sidebar does, to first frame (`openpage`) | 93.2–95.9 ms | 93.7–94.0 ms |
| Long note, detached open to first frame (`open`) | 121.5–146.8 ms | 122.2–139.2 ms |
| Long note scroll: p99, dropped | 0.85–0.88 ms, 0 | 0.87–0.89 ms, 0 |
| 5,000 pages: the hub opened to its 200-backlink footer (`vault`) | 179.1–182.2 ms | 180.7–183.6 ms |
| 5,000 pages: summaries fetch | 13.9–14.4 ms | 13.5–15.0 ms |
| 5,000 pages: the sidebar tree after one edit (mean of 5) | 92.0–96.1 ms | 92.9–94.4 ms |
| 5,000 pages: Latin keystroke p50, worst stall after a save | 1.3 ms, 3.1–6.7 ms | 1.3 ms, 4.0–6.0 ms |

No change beyond run-to-run noise: the subpages come from the observation the footer already had, and a page without
subpages costs one pass over the summaries.

iPhone 17 Simulator, Release, the same way (three alternating installs each, a fresh store per run, `bench` held):

| | Base | Parity |
|---|---|---|
| `editoropen`: the process's first editor, to first frame | 127.8–332.9 ms | 132.6–153.8 ms |
| `editoropen`: a second editor, to first frame | 80.6–105.7 ms | 91.0–101.6 ms |
| `journal` (367 days): open to first frame | 180.5–223.1 ms | 191.0–199.4 ms |
| `journal`: per-step work p50 / p99, steps over 8 ms | 0.15 / 5.71–5.74 ms, 2 each | 0.15 / 5.57–5.81 ms, 0–3 |

The same within the Simulator's noise (the iPhone drops one summaries observation per editor; each journal day gets
the stock find interaction).

BitKit: `swift test`, 91 tests in 20 suites pass. No new tests: the shared rules added here live in `Apps/Shared`
(`PageTree.subpages`, `PageUndo`) or are moved code (`EditCommands.taskAtEnd`, `PageText.Stats.figures`).

## Kept as idiom

Menu bar and shortcuts, split view and tabs, the corner word count, Focus Mode, hover link previews (touch and hold on
iPhone), rename in place, drag to reorder properties (a sheet on iPhone), table structure in place, the calendar embed as
a month grid, heading markers in the margin, the Korean spelling marks, recents in Open Quickly (cards on iPhone),
window restoration (Open to on iPhone), swipe actions (context menus on the Mac), haptics and quick actions, the
command-line tool. Each is the same feature in the platform's own form, or something only one platform has room or
reason for; the inventory says which.

## Proposed decisions

| # | Decision | Why |
|---|---|---|
| parity-1 | The Mac lists a page's subpages under its text, as the iPhone does (M5-11): before the footer, in the editor's bullet and body size, ⌥-click to the other pane, the sidebar's menu on right-click. Not draggable: the sidebar's drag code is the outline view's and doesn't carry over | The owner's request |
| parity-2 | Undo for Move to Trash and Move is one shared rule. On the Mac it lives on the window's undo manager after the window has left a trashed page, so ⌘Z right after puts the page back, from the sidebar or the next page's text, as Finder does | Finder's model; the Mac clears the window's undo on every page load, so this is the one place a step survives |
| parity-3 | iPhone page menu gains Duplicate, in the page section | The Mac's File ▸ Duplicate |
| parity-4 | Both Aa's show characters, words and reading time (`PageText.Stats.figures`) | One count model |
| parity-5 | A collection page on iPhone has the same page menu as any page, under its own view and properties sections | A collection is a page (M5-12) |
| parity-6 | An iPhone embed's title menu has New Page | The Mac block's New |
| parity-7 | The Mac has File ▸ New Task (no shortcut), and Tasks' empty state offers New Task instead of Open Today | The iPhone Tasks' + |
| parity-8 | A page shown anywhere in a Mac window gets the sidebar's page menu | The iPhone's "one page menu everywhere" (B4, B6) |
| parity-9 | iPhone Settings has the Mac's Pages section (default font and width) | A device preference both apps honor |

## For the lead

- **rend-a's Aa sheet**: parity-4 changed only the counts row of `PageSettingsSheet.swift` (three figures from
  `stats.figures`, spacing 36). If rend-a's list rebuild replaces that row, take `PageText.stats(text).figures` as its
  values (characters, words, min read).
- **rend-a's Settings**: parity-9 adds one line to the iPhone form in `Apps/Shared/SettingsView.swift`
  (`PageDefaultsSection()` first).
- **Copy Link**: the subpage and saved-search menus reuse the sidebar's items, so rend-a's rename of "Copy Link" carries
  over by itself.
- Fable's area: two small hooks in BitTextKit, not geometry or drawing: `MacCollectionPane.trash` (the row menu's
  Move to Trash goes through the app's undo) and `BitTextView.startTaskAtEnd` now calls `EditCommands.taskAtEnd`.

## Left

- Wording: Mac Tasks "Check"/"Complete" vs iPhone "Mark as Done"; journal gaps "Write in" (Mac) vs "Write on" (iPhone).
- Reschedule is written twice (`TaskReschedule`, `Store.reschedule`) with the choices twice; an untangle item.
- The iPhone collection screen's + in a calendar view adds an undated row; the Mac dates it today (or the month's 1st).
- iPhone Find in a collection page or a journal day doesn't scroll the outer list to a match below the screen (the text
  views don't scroll themselves); those texts are short.
- Later, iPad: Sort/Group/Filter on an embed, column widths, more hardware-keyboard commands.
