# Design pass, Mac half: results

Date: 2026-11-30. Branch `worktree-agent-a793300692e87b7f8`, from `m5` at 77124a6. Audit: [native.md](native.md) (TOP 30),
motion rules: [wave.md](../archive/brainstorm/wave.md). Every launch used a scratch store with `-BitBackground YES` and quit by itself; no HID
events, no AppleScript. Screenshots are the in-app snapshot (`-BitSnapshot`), which cannot draw stock checkboxes,
layer-backed cards, glass toolbar items, menus or SwiftUI; where it can't draw something, the check is logged instead
(`-BitShow designcheck | menus | findbar | sidebarend`, see "Checks" below).

## Tally

Of the 23 Mac items in my scope: 18 done, 4 partly done (6, 11, 17, 27), 1 skipped (30). The Settings window (scope item 2) is done.

| # | Item | Status | What landed / why not |
|---|---|---|---|
| 1 | Edit menu | **Done** | Delete; Find ▸ Find and Replace…, Use Selection for Find ⌘E, Jump to Selection ⌘J (all `performTextFinderAction:`, the find bar's own actions); Spelling and Grammar (Show ⌘:, Check Document Now ⌘;, Check Spelling While Typing); Substitutions (Show, Smart Copy/Paste, Smart Quotes, Smart Dashes, Text Replacement); Transformations; Speech. **Text Replacement is on by default**; every toggle is remembered for all editors and across launches (`TextPreferences`, like TextEdit). Grammar checking and Correct Spelling Automatically are not offered (PLAN §0.6, no AI/autocorrect). AppKit adds AutoFill, Dictation and Emoji & Symbols; Writing Tools is still stripped. |
| 2 | File menu parity | **Done** | Open in New Tab, Rename…, Move To ▸ (the tree, Top Level first, current parent checked), Duplicate ⇧⌘S, Pin/Unpin (title flips), Icon & Color…, Share…, Copy Link, Move to Trash ⌘⌫. They act on the right-clicked sidebar row, else the selected row while the sidebar has the focus, else the open page (`targetPageId`). ⌘⌫ while any text has the focus still deletes to the start of the line (the action hands it back to the key window's text view). |
| 3 | Menu housekeeping | **Done** | Debug menu only in Debug builds; Help menu (`NSApp.helpMenu`: the system search finds every command); Window ▸ Bring All to Front; View ▸ Show/Hide Sidebar (AppKit retitles it, checked) and Show/Hide Toolbar (our delegate retitles it), Customize Toolbar…, Enter Full Screen ⌃⌘F, Word Count. Menu order is bit, File, Edit, Insert, Format, View, Go, Window, Help. |
| 4 | Share | **Done** | Toolbar `NSSharingServicePickerToolbarItem` (last item), File ▸ Share…, sidebar ▸ Share (the system submenu). Items: the page as a `.md` file with front matter (`Export.markdownFile`), plus its share link when it has one. PDF stays in File ▸ Export as PDF… / Print… (proposed decision 4). |
| 5 | Sidebar keyboard | **Done** | Return renames in place, Delete / Forward Delete / ⌘⌫ move to the Trash, type to select (`typeSelectStringFor`), Pinned and Pages headers collapse (the system's Show/Hide on hover), remembered. Rename returns the focus to the row. |
| 6 | Tasks and collections: selection, keys, menus | **Partly** | Tasks: done (below, item 13). Collections: rows of the table, list and gallery get a right-click menu (Open, Open in New Window, Copy Link, Move to Trash, the sidebar's order). Arrow keys and a selected row in collections are **not** done: the pane lives inside the page's text, and the text keeps the keys (proposed decision 7). |
| 7 | Toolbar | **Done** | New Page (`square.and.pencil`), Share, Day as an `NSToolbarItemGroup` of three buttons (‹ Today ›, one glass capsule like Back/Forward, no more mixed segmented control), tooltips with keys on every item ("Back (⌘[)", "Today (⌘T)", "Go to Date (⇧⌘D)", "New Page (⌘N)"), customization with an autosaved configuration and Open Quickly, space and flexible space in the palette. Aa is now labelled "Page Settings" and has a menu twin (Format ▸ Page Settings…). |
| 8 | Window | **Done** (full screen and tiling unverified) | `tabbingMode = .automatic`, `contentMinSize` 640 × 420, `.fullScreenPrimary`. Full screen and Stage Manager can't be checked without bringing bit to the front. |
| 9 | Sidebar context menu | **Done** | Three groups: Open in New Tab, Open in New Window, New Subpage / Rename…, Move To ▸, Duplicate, Pin, Icon & Color…, Copy Link, Share ▸, Export as Markdown… / Move to Trash. Each has a File-menu twin with the same name. |
| 10 | Format | **Done** | Check marks from the parse: Bold, Italic, Code (inside the span), Heading/Subheading/Body/Bulleted/Numbered/Quote/Task (the caret's line). New: Code, Heading ⌥⌘1, Subheading ⌥⌘2, Body ⌥⌘0, Bulleted List, Numbered List, Quote (`EditCommands.setLineFormat`, over every selected line, toggles back to body). Font and Page Width are submenus. The text's right-click menu has a Format submenu after Paste. bit's dialect has no strikethrough or highlight, so those aren't offered. |
| 11 | Named undo | **Partly** | Bold, Italic, Code, Link to Page, Task, every Format line command, Insert <block>, Check Task / Uncheck Task / Complete Task (shared, so the iPhone gets it too), Insert Attachment(s), Insert Text (dropped files), Change View, Remove Collection View. Not done: scrolling to what an undo changed, and undo for sidebar moves (store moves aren't in an undo manager). |
| 13 | Reschedule | **Done (Mac)** | `Store.reschedule` (a line's date rewritten in its text, a repeat rule kept, or ` @date` added; a row's date property set). Tasks' right-click ▸ Reschedule ▸ Today, Tomorrow, Next Week (the first day of next week per Settings ▸ Journal), Pick Date… (stock calendar popover on the row). The iPhone can call the same store method. No menu-bar twin yet (proposed decision 6). |
| 15 | Settings | **Done** | See "Settings window" below. |
| 17 | Dock menu, About, Handoff | **Partly** | Dock menu: New Page, Today, Open Quickly…; About shows one line of credits. Handoff not done: it needs the iPhone side and one signing team, and PLAN M9 (D15) owns it. |
| 18 | Quick Look | **Done (Mac)** | Every attachment on the page is in the panel (Left/Right pages through them), the clicked one first; it zooms from and to its place in the text (`sourceFrameOnScreenFor`, `transitionImageFor`); `NSApp.activate()` before the panel shows. |
| 20 | Journal | **Done** | Day headers at 22 pt (Title 1, `titleScale`), as on the iPhone; right-click a day: Open Page, Open in New Window (besides the hover button); right-click a gap marker: the same choices as a click, each "Write in <day>", plus Go to Date…. Not done: restoring the scroll position per window. |
| 22 | Type styles, empty states | **Done** | Tasks group headers at Title 3 (15 pt, bold), the empty title at Title 2, and an Open Today button under it. |
| 25 | Word count | **Done** | A quiet button: a click shows the other count (words or characters), then the reading time, then back; remembered. View ▸ Word Count hides or shows it in every window. |
| 26 | Verify in a real window | **Done, one left** | Find bar: shows at the top of the editor, under the toolbar, over the container document view (`findbar visible true bar (0, 70, 1274, 32)`), screenshot `mac-after-findbar-light.png`. Sidebar footer: with 40 extra pages scrolled to the end the last row sits 90 pt above the window's bottom, inside an 80 pt bottom inset, clear of New Page (`mac-after-sidebar-end-light.png`). The focus-ring rule for stand-alone property fields wasn't changed. |
| 27 | Motion | **Partly, as wave.md says** | A Tasks row that leaves fades and the rows below slide up (`removeRows(at:withAnimation: [.effectFade, .slideUp])`, off with Reduce Motion), instead of the list redrawing; a second check during the linger no longer rebuilds the table. Go to Date stays a jump (wave.md §4.3 item 7: an animated scroll across a year builds hundreds of text views). The tick stays the stock checkbox. Properties-reorder settle (wave candidate 4) not done. |
| 28 | Insert menu | **Done** | Date…, Table, Image or PDF…, Collection View… / Code Block, Math Block, Inline Math, Callout, Divider: the slash commands' own edits, the pickers for images and collections. |
| 29 | Drag and drop | **Done** | A sidebar page drags out as a `.md` file promise (Finder, Mail) and as `[[Title|p:id]]` text (a bit page takes it as a link); moving inside the tree still works, pinned rows only drag out. From Finder: `.md` / `.txt` files dropped on the sidebar become pages (on a page: its subpages); dropped into the editor, their text goes in where they're dropped (one undo step). Images and PDFs still drop in as attachments. |
| 30 | Trash as a sidebar place | **Skipped** | Not trivial (a fourth content mode); the Trash window stays. |
| A8 | Daily title language, default font and width | **Done** | See Settings. |
| 12, 14, 16, 19, 21, 23, 24 | iPhone items | Not mine | The iPhone agent's. |

### Settings window (scope item 2)

`SettingsWindowController`: an `NSWindowController` window, `.titled, .closable, .fullSizeContentView`, toolbar style
`.preference`, panes General, Journal, Sync as selectable toolbar items. The title is the pane's name; the last pane is
remembered; there is no Minimize or Zoom. Each pane is a SwiftUI `Form` with `.formStyle(.grouped)`,
`.scrollContentBackground(.hidden)`, `.contentMargins(.top, 8, for: .scrollContent)`, `.scrollEdgeEffectStyle(.soft, for: .top)`,
500 pt wide, `fixedSize` vertically, in an `NSHostingController` with `.preferredContentSize`; the window keeps its top edge
and takes each pane's height (animated when visible; it also follows a pane that changes height, such as Sync after sign-in).
Measured: General 262 pt, Journal 317 pt, Sync 226 pt (signed out).

- **General** (Mac only): Font and Width for pages without their own (`PageDefaults`, device preferences, never written into pages; a page's Aa always wins; `-BitFont` still wins for a launch).
- **Journal**: Week starts on, **Daily note titles** (System Language / English / 한국어, `DailyNotes.titleLocale`, used by every new daily note and by the merge's implicit base), Edit Daily Template….
- **Sync**: Server and Sign Out, or Sign In…; Devices with Remove (confirmation kept).

The shared file is now sections (`JournalSettingsSection`, `SyncSettingsSections`, `PageDefaultsSection`) plus two
containers: `SettingsPaneView` (Mac panes) and `SettingsView` (iPhone, one form, same `SettingsView { … }` call). The
iPhone now also shows the Daily note titles picker; its sign-in row reads "Not signed in" with the button trailing.
The iPhone build succeeds; how the iPhone presents the form stays the iPhone agent's.

## Other things that make the Mac feel native

- Format ▸ Page Settings… and Format ▸ Font / Page Width submenus: every toolbar item has a menu command (HIG).
- File ▸ Move to Trash keeps working from the menu while the editor has the focus; ⌘⌫ in any text (editor, journal day, rename field, Open Quickly) stays "delete to line start".
- The Tasks selection is the system's selection color, drawn behind the 720 pt readable column only (a full-width highlight looked detached from the centered rows).
- New Subpage expands its parent in the sidebar; Move To expands the new parent and keeps the open page selected.

## Screenshots

In `screenshots/` (in-app snapshot, 1600 px wide). "before" is `m5` at 77124a6, "after" is this branch's head; both
from Release builds on fresh seeded scratch stores. After shots draw the window's frame view (`-BitSnapshotChrome YES`),
so the title and subtitle show; glass toolbar items, stock checkboxes and gallery cards don't draw in either.

| Screen | Light | Dark |
|---|---|---|
| Page with sidebar | mac-before-page-light.png, mac-after-page-light.png | mac-before-page-dark.png, mac-after-page-dark.png |
| Journal | mac-before-journal-light.png, mac-after-journal-light.png | mac-before-journal-dark.png, mac-after-journal-dark.png |
| Tasks (first task selected) | mac-before-tasks-light.png, mac-after-tasks-light.png | mac-before-tasks-dark.png, mac-after-tasks-dark.png |
| Collection (gallery) | mac-before-collection-light.png, mac-after-collection-light.png | mac-before-collection-dark.png, mac-after-collection-dark.png |
| Settings, General / Journal / Sync | mac-after-settings-{general,journal,sync}-light.png | mac-after-settings-{general,journal,sync}-dark.png |
| Find bar over the page | mac-after-findbar-light.png | |
| Sidebar scrolled to the end | mac-after-sidebar-end-light.png | |

**The Settings shots show only the title and the pane toolbar**: SwiftUI draws its forms in layers that neither the PDF
path, `cacheDisplay` nor `ImageRenderer` (tried all three) can draw from inside the app, and screen capture is shielded.
The forms' contents are listed above; please look at the window itself once. Menus can't be drawn either; their full
contents, keys and the toolbar items are logged by `-BitShow menus` (sample below).

## Checks (logged, no system events)

`-BitShow designcheck` on a seeded store:

```
design: in **quiet**: Bold true Italic false
design: Format > Bulleted List: line now "- Good tools are **q", checked true, undo Undo Bulleted List
design: Insert > Divider: ends with "ools\n---", undo Undo Insert Divider
design: sidebar item with the sidebar open: Hide Sidebar
design: settings general: title General frame (500.0, 262.0) top 751.0
design: settings journal: title Journal frame (500.0, 317.0) top 751.0
design: settings sync: title Sync frame (500.0, 226.0) top 751.0
design: duplicate opened On writing slowly copy
design: sidebar menu: Open in New Tab, Open in New Window, New Subpage, |, Rename…, Move To ▸ (18), Duplicate, Pin, Icon & Color…, Copy Link, Share, Export as Markdown…, |, Move to Trash
design: share items ["On%20writing%20slowly.md"]
design: tasks first responder is table TasksTableView
```

`-BitShow menus` (a daily note; the "(off)" markers are left out: a background launch has no main window, so most items log as disabled):

```
toolbar bit.history: Back/Forward hidden=true Back(Back (⌘[)) Forward(Forward (⌘]))
toolbar bit.day: Day hidden=false Previous Day(Previous Day (⌥⌘[)) Today(Today (⌘T)) Next Day(Next Day (⌥⌘]))
toolbar bit.goToDate: Go to Date tip=Go to Date (⇧⌘D) hidden=true
toolbar bit.newPage: New Page tip=New Page (⌘N)
toolbar bit.settings: Page Settings tip=Font, width and sharing for this page
toolbar bit.share: Share tip=Share this page
menu File: New Page[⌘N], New Subpage[⌥⌘N], New Collection, New Window[⇧⌘N], |, Open Quickly…[⌘O], Open in New Tab, Open in New Window, |, Close[⌘W], Close All[⌥⌘W], |, Rename…, Move To, Duplicate[⇧⌘S], Pin, Icon & Color…, Revert To, |, Share…, Copy Link, Export as Markdown…, Export All as Markdown…, Export Collection as CSV…, Export as PDF…[⇧⌘P], |, Print…[⌘P], |, Move to Trash[⌘⌫]
```

Tests: `swift test` in BitKit, 54 pass (2 new in `DesignPassTests`: line formats toggling over a selection; reschedule
of a line and a row plus duplicate). iPhone (`BitiOS`, iPhone 17 Simulator) and Mac builds succeed.

## Benchmarks (Release, same machine, before = 77124a6, after = head; the other agent was building at times)

| | Before | After |
|---|---|---|
| Typing p50 Latin / Korean / structural, 6 runs each, interleaved | 2.8, 2.8, 3.0, 2.8, 2.7, 2.6 / 2.3–2.5 / 2.9–3.5 | 2.9, 3.0, 2.9, 2.9, 2.6, 2.9 / 2.3–2.4 / 2.9–3.6 |
| Long note scroll: p99, dropped, height changes | 1.01–1.25 ms, 0 of 1,032, 0 | 1.44 ms (1.23 after full layout), 0 of 1,032, 0 |
| 500-row table: open, p50 / p99, dropped | 279–305 ms, 2.8–3.0 / 8.6–10.0, 4 | 308 ms, 2.84 / 8.9, 4 |
| Journal, 366 days: open, scroll p50 / p99, dropped | 43–52 ms, 1.42–1.6 / 4.4–5.4, 0 | 52–60 ms, 1.46–1.5 / 4.3–5.0, 0 |

Typing is unchanged within the noise (Latin median 2.8 before, 2.9 after; one outlier run each side). Text Replacement on
costs nothing measurable (the same build with it off: 2.7–2.9 vs 2.8–2.9). **Journal open is about 8 ms slower**: the day
headers are 22 pt instead of 32, so more days fit on the first screen and more live text views are built; scrolling is
the same or better.

## Proposed decisions (for PLAN §15f)

1. **Settings window**: panes General, Journal, Sync in a `.preference` toolbar; the Mac's General holds the font and width of pages without their own, as device preferences (not synced, never written into pages). The iPhone keeps one form and may adopt `PageDefaults` later.
2. **Daily note titles**: System Language / English / 한국어, a device preference that names new daily notes only (titles already written stay). A custom format (PLAN §8) is left for later.
3. **Duplicate** (⇧⌘S): "<title> copy" right after the page, with its properties, icon, Aa and print settings (a collection: its schema and views, no rows); not its subpages, pin, share link or history. Daily notes and the template can't be duplicated.
4. **Share** is the page as a Markdown file, plus its link when shared. PDF stays in Export as PDF… and Print… (where the template is chosen).
5. **⌘⌫ / Delete** in the sidebar move a page to the Trash with no confirmation (Trash ▸ Put Back undoes it); in text, ⌘⌫ keeps deleting to the start of the line.
6. **Tasks**: a click still opens the page; the list takes the keyboard when Tasks opens (arrows, Space checks, Return opens, ⌘↩ new window); Reschedule offers Today, Tomorrow, Next Week (the first day of next week by the week start) and Pick Date…, in the right-click menu only for now (a Tasks menu-bar twin can come with an iPhone Tasks menu).
7. **Collections in a page** get right-click menus but no keyboard row selection: the text keeps the arrow keys.
8. **Substitutions**: Text Replacement on by default; Smart Quotes, Smart Dashes and Smart Copy/Paste off until turned on; choices remembered app-wide. Grammar and automatic spelling correction stay off and aren't offered (§0.6).
9. **Text files in**: `.md`/`.txt` dropped on the sidebar become pages (titled by their `# ` first line or the file name; YAML front matter stays text until 3-5); dropped into a page, their text is inserted.
10. **Tabs** follow the system's "Prefer tabs" setting; File ▸ Open in New Tab always makes a tab.
11. **Mac journal day headers are 22 pt**, matching the iPhone (M5-17); the stream opens about 8 ms slower for it.
12. **Handoff** stays with M9 (D15); the Help menu holds the system search only (no help book).

## Risks and notes for the merge

- ⌘⌫ routing and Quick Look's `NSApp.activate()` were checked only in process: a background app has no key window, so the real key path (menu, then `trashPage` handing ⌘⌫ back to the text) needs one try by hand: type in a page, press ⌘⌫, the line start goes and the page stays.
- Full screen, tiling, tab bar items and the toolbar's look (glass grouping of the Day group) need one look in a real window; the snapshot draws none of them.
- Shared files the iPhone agent may also touch: `Apps/Shared/SettingsView.swift` (mine; rewritten into sections, `SettingsView { }` unchanged), `BitTextView+Shared.swift` (undo names, `selectTitle`, attachment helpers), `EditorCallbacks.swift` (`pick`, Mac-only `contextItems`), `Apps/Shared/Export.swift` (`markdownFile`), `PageSettings.swift` (`PageDefaults`), `LaunchOptions.swift` (`-BitSnapshotChrome`). BitKit: `DailyNotes.titleLocale` is now the default locale of `dailyPage`, so the iPhone's new daily notes follow the setting too.
- The toolbar configuration is autosaved from now on: anyone who customizes it keeps their layout, and toolbar items added later won't appear for them until they reset it (the usual AppKit behavior).
- `NSSharingServicePickerToolbarItem` and `standardShareMenuItem` write a temporary `.md` each time they're built (small, in the temp folder).
