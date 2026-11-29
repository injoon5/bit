# Design pass: native look and feel (research digest and audit)

Date: 2026-11-30. Branch `m5`. Scope: make both apps look and feel like first-party apps, Mac first.
Constraints held throughout: Apple's standard sizes, no accessibility or Dynamic Type work, no middle dots in UI text,
stock components unless really needed, private APIs only when guarded and clearly nicer.
Tags: **[small]** an hour or two, **[big]** needs its own plan item. Items inside a section are ranked, best first.
File:line references are to branch `m5` as of this date. "Not checked" means I did not verify it in code or on screen.

How I worked: read PLAN §0, §1, §10, §15 to §15f, `research/m5/results.md`, `best-in-class.md`, looked at every
Mac and iPhone screenshot in `research/m5/screenshots` (Mac ones are drawn in-app, so they show no toolbar,
no title bar and no stock controls; chrome findings below come from code), then read `Apps/Mac`, `Apps/iOS`,
`Apps/Shared` and the Mac and iOS text views in `Packages/BitTextKit`.

## HIG sources and the rules that shaped this audit

Fetched from Apple's HIG data files (the normal HTML pages are script-rendered and return only a title): designing for macOS and iOS,
materials, layout, typography, color, sidebars, split views, toolbars, windows, the menu bar, menus, context menus, keyboards,
pointing devices, text fields, text views, lists and tables, outline views, popovers, sheets, alerts, buttons, segmented controls,
search fields, collections, settings, undo and redo, drag and drop, file management, writing, motion, tab bars, scroll views.
**Two pages did not load**: date pickers (404) and navigation bars (404; the HTML title says it merged into Toolbars). For those and for
macOS text-style sizes (Title 1 is 22 pt, Title 2 17, Title 3 15, Body 13) I used my own knowledge; verify before relying on the numbers.
The typography page was only partly read. App icons were not fetched (branding is a separate job).

The HIG rules that changed what I recommend:
- Toolbars: **every toolbar item must also be a menu command**; one prominent primary action; the system makes the overflow menu; do not
  put Settings in the toolbar; personalization of toolbars is recommended on Mac (designing for macOS).
- Menus and the menu bar: order App, File, Edit, Format, View, app-specific, Window, Help. File has Duplicate, **Rename…, Move To…**.
  Show or Hide labels flip with state. Disable, never hide, in the menu bar. Window menu has Bring All to Front.
- Context menus: **at most about three groups, no shortcuts shown, every command also reachable from the menu bar or toolbar**,
  destructive last, one submenu level, and the same menu everywhere the same item appears.
- Sidebars: two levels at most (bit's page tree is deeper by design, M0-15; keep the disclosure rows), collapsible group headers,
  nothing critical at the bottom, size follows the System Settings sidebar size.
- Keyboards: custom shortcuts only for frequent commands, never reuse a standard one; modifier order Control, Option, Shift, Command;
  ⇧⌘S is Duplicate, ⌥⌘T toggles the toolbar, ⌃⌘F is Full Screen, ⌘T is the fonts window (bit has none, so ⌘T for Today is safe).
- Alerts: rare and irreversible only; verb buttons; never "OK" except to inform; Cancel is never default; Esc and ⌘. cancel.
- Sheets (iOS): Cancel leading, Done trailing, grabber on resizable sheets, confirm on swipe-dismiss with unsaved input.
- Popovers: small, one at a time, transient, save work on dismiss; on iPhone use a sheet.
- Settings (macOS): ⌘, in the App menu, toolbar panes, window title is the pane name (or "bit Settings" for one pane), last pane remembered,
  Minimize and Zoom dimmed, task options live where the task happens (sort and filter stay in the collection bar, not in Settings).
- Search fields: on Mac, a search field at the top of a sidebar is meant to filter the sidebar; in the toolbar's trailing side it searches
  the list. bit's sidebar field opens Open Quickly (M2-2), which is a launcher, not a filter. Fine for Spotlight-style quick open; noted.
- Undo: name the action, **scroll to what changed**, no arbitrary cap, shake alert reads "Undo " plus your noun phrase.
- Drag and drop: same container moves, other containers copy; offer a menu command too; make drops undoable; drag to Finder as a file.
- Writing: verbs on buttons, title case for controls, empty states say what to do next with a button when possible, plain errors.
- Segmented controls: do not mix text and images in one control; on Mac use icon-only segments with tooltips for view switching.

---

## 0. What "native" means in practice (the bar I audited against)

These are the habits that make Finder, Notes, Mail, Reminders, Things 3, NetNewsWire, Tot and Xcode feel like one family.

- **Every command is in the menu bar, with its shortcut, and the menu item shows state** (checkmark on Bold when the caret is
  in bold, Sidebar says Show or Hide). Help search finds commands because they are menu items.
- **The window remembers everything**: size, position, sidebar width, which page, scroll position, expanded rows, selection.
- **The toolbar holds few, labelled, tooltipped items**, with navigation at the leading edge and one Share at the trailing edge.
- **Sidebar rows behave like Finder**: Return renames, Delete trashes, type to select, arrows expand and collapse, drag out
  gives a file, section headers collapse on hover.
- **Text views behave like system text**: Find bar, Spelling and Grammar, Substitutions, Transformations, Speech, Services,
  Look Up, text replacement, Emoji and Symbols, drag and drop of text, files and images.
- **Selection is always visible and keyboard operable**: lists have a selected row, arrows move it, Return opens, Space previews.
- **Context menus are complete and match the menu bar**; the same actions appear in the same order everywhere a page is shown.
- **Sheets for window-modal tasks, popovers for small anchored edits, panels for launchers**; alerts only for real choices,
  and destructive things offer Undo instead of a confirm.
- **Motion is short and system-made** (about 0.2 to 0.35 s), nothing animates on keyboard actions, no sounds.
- **Materials come from the system**: sidebar glass, toolbar glass, scroll edge effects. No custom blur, no fixed colors.
- **Settings has panes in a toolbar**, applies changes at once, never has OK/Cancel, and the window cannot be minimized.
- **iPhone**: large title only on root lists, one back button and nothing else on the leading side, at most three trailing
  glass items, sheets with detents and a visible Done, swipe actions that mirror the context menu, haptics only on outcomes,
  hardware-keyboard shortcuts through the menu system so the Command-hold panel lists them.

## 1. Where bit already matches (do not touch)

- Stock `NSSplitViewController` with a `.sidebar` item on the system glass, `allowsFullHeightLayout`, autosaved divider
  (`MainWindowController.swift:43-46`, `:64`). Source-list `NSOutlineView` with real group rows (`SidebarViewController.swift:67`).
- Unified toolbar, transparent title bar, full-size content, title plus path subtitle (`MainWindowController.swift:29-34`, `:191-192`).
- `isNavigational` back and forward group, hidden until there is history (`:486-493`, `:205`).
- Window restoration with a page or place per window, secure restorable state (`AppDelegate.swift:245`, `:262-268`).
- Tabs enabled (`MainWindowController.swift:35-36`, `newWindowForTab` at `:274`).
- Complete Edit-menu plumbing: Services submenu registered (`AppDelegate.swift:281-284`), Writing Tools stripped (`EditMenuCleaner.swift`).
- Open Quickly as one `NSGlassEffectView` slab; completion menu in the system's menu metrics (M2-2, M2-3).
- iPhone: large title on the Library, search in the bottom toolbar (`LibraryViewController.swift:104-128`), `UIContentUnavailableConfiguration`
  empty states (`TasksViewController.swift:153`, `CollectionViewController.swift:291-321`), swipe actions mirrored by menus,
  glass keyboard bar, Home Screen quick actions (`AppDelegate.swift:105-141`), restoration activity (`:143`).

---

# PART A: MAC

## A1. Window and toolbar

**What the HIG and great apps do**
- A resizable main window with a sensible minimum, restored exactly. Full screen, Stage Manager and tiling work because the window
  declares `fullScreenPrimary` and a min size that fits the split view.
- Toolbar: sidebar toggle, then navigation, then the title, then trailing actions with the most important one last (Share).
  Items have labels (shown in the customization palette) and tooltips, icons are SF Symbols at the toolbar's own size.
  Notes: sidebar, then New Note, view options, delete, lock, share, format, search. Things 3: New To-Do, Share, Search.
- Toolbar items that belong together sit in a group so the system draws one glass capsule (macOS 26 and later).
- `tabbingMode = .automatic` so the user's "Prefer tabs" setting decides; Finder, Notes and Xcode follow it.

**What bit does**
- `MainWindowController.swift:28-39`: 1180 by 820 default, `.fullSizeContentView`, transparent title bar, `.unified`,
  `tabbingMode = .preferred`, restorable. No `contentMinSize`, no `collectionBehavior` set (`:67-68` only frame autosave).
- Toolbar (`:473-476`): sidebar toggle, tracking separator, back/forward group, flexible space, Day segmented control, Go to Date button, "Page" (Aa).
  `toolbarAllowedItemIdentifiers` equals the defaults (no palette extras); `searchItemID` is defined (`:471`) and never used.
- No Share, no New Page, no Find in the toolbar. New Page lives only in the sidebar footer and ⌘N.
- Day control is a bare `NSSegmentedControl` in `item.view` (`:498-506`), while Back/Forward is a real `NSToolbarItemGroup`. Two styles in one bar.
- Focus mode hides the whole toolbar with `toolbar.isVisible = false` (`:318`).

**Change**
- [small] Add a trailing **Share** item: `NSSharingServicePickerToolbarItem` offering the page as a Markdown file, a PDF and (when shared) the link.
  Same menu appears in the sidebar context menu and File menu. This is the single most "Mac" item missing.
- [small] `tabbingMode = .automatic`. With `.preferred`, File > New Window (⇧⌘N) opens a tab, which contradicts its name; Notes and Finder let the system pick.
- [small] Set `window.contentMinSize` to about 640 by 420 (sidebar 210 plus editor 420 plus divider) so tiling and Stage Manager never squeeze the split view;
  set `collectionBehavior.insert(.fullScreenPrimary)` and check View > Enter Full Screen exists. Verify that full screen keeps the toolbar and sidebar working.
- [small] Make Day a `NSToolbarItemGroup` (two chevron images plus a "Today" item, momentary) so it gets the same glass grouping and label as Back/Forward. The HIG says not to mix text and images in one segmented control; Calendar.app's `‹ Today ›` is the precedent if you keep it as one capsule on purpose.
- [small] Add a **New Page** item (`square.and.pencil`, ⌘N) at the trailing side before Share; keep the sidebar footer. Reminders and Notes both have the compose affordance in the window frame.
- [small] Tooltips on every item that name the key where there is one (Back "Back (⌘[)", Forward, Go to Date "(⇧⌘D)"). Today only Open Quickly has one that names a key.
- [small] **Toolbar personalization** (HIG, designing for macOS): `allowsUserCustomization = true`, an `autosavesConfiguration`, and palette extras (New Page, Share,
  the already defined but unused Open Quickly item `searchItemID`). This also adds View > Customize Toolbar…, and the HIG rule that every toolbar item has a menu command means
  Page settings needs one too (Format > Page Settings…, ⌘, is taken by Settings; no key needed).
- [small] Replace the zero-height `SoftEdgeAccessory` trick (`MainWindowController.swift:60`, `:652`) with the 27 SDK's own scroll-pocket or edge-effect API if the headers expose one
  (check `NSScrollView` and `NSScrollPocket` in the 27 SDK). If not, keep it. A guarded private hook is a fallback, not a first choice.

## A2. Sidebar

**What the HIG and great apps do**
- Sidebar for navigation only; two levels of sections; group headers collapse (a "Hide/Show" text appears on hover in Finder, Mail, Notes).
- Rows: symbol, title, secondary trailing count. Row height follows System Settings > Appearance > Sidebar icon size (`rowSizeStyle = .default`).
- Keyboard: arrows move, right/left expand/collapse, Return renames (Finder, Notes), Delete or ⌘⌫ moves to the Trash, type-to-select.
- Drag out gives a real object: Finder gets a file, Mail gets an attachment, a text view gets a link.
- Context menu: Open in New Window/Tab, New, Rename, Duplicate, Copy Link, Share, Move to Trash, in that order.
- Selection highlight is the system's; do not restyle it. Badges are plain numbers.

**What bit does**
- Source list, group rows for Pinned and Pages, section rows are not collapsible: `shouldShowOutlineCellForItem` returns false for sections (`SidebarViewController.swift:136` of the data-source block).
- `autosaveExpandedItems = false` with the expansion set in `UserDefaults` by hand (`:71`, `expandedKey`). Fine.
- Selection ignores pinned duplicates (a page in Pinned and in Pages highlights only the tree row), by design (M4-25).
- Drag: one private pasteboard type `dev.ij5.bit.page`, local move only (`:72-73`). Dropping a page on Finder, Mail or an editor does nothing.
- No `keyDown` handling, no `typeSelectStringFor`, no Return-to-rename, no Delete. Rename exists only in the context menu (`:424`).
- Context menu (`:418-431`): Open in New Window, New Subpage, Rename, Icon & Color…, Pin, Export as Markdown…, Move to Trash. No Duplicate, no Copy Link, no Share, no Open in New Tab.
- Search field accessory is a launcher that opens the Open Quickly panel (M2-2): a deliberate design call, kept.
- Footer "New Page" is a bottom accessory with hand-measured alignment (`SidebarFooterController`, `MainWindowController.swift:547-650`). In the in-app Mac screenshots
  the footer text paints over the last row ("한국어로 쓰기" under "New Page" in `mac-calendar-bitview-light.png`); verify the scroll inset in a real window.

**Change**
- [small] Keyboard: Return on a page row starts rename, Delete (or ⌘⌫ validated so it is enabled only when the sidebar is first responder, never the editor, where ⌘⌫ means delete to line start) moves it to the Trash.
  Implement in a small `NSOutlineView` subclass `keyDown`, plus File > Move to Trash showing ⌘⌫ when enabled.
- [small] Type to select: implement `outlineView(_:typeSelectStringFor:item:)` (view-based outline views need it).
- [small] Collapsible Pinned and Pages headers: return true from `shouldShowOutlineCellForItem` for sections, so the system draws its "Hide/Show" on hover, and persist collapsed state with the expanded set.
- [small] Context menu: add **Duplicate**, **Copy Link** (writes `[[Title|p:id]]`, the form the editor already understands), **Share** (the system share submenu), **Open in New Tab**, and cut it to the HIG's three groups: Open and New, then Rename, Icon, Pin, Duplicate, Share and Export together, then Trash (today there are four groups, `SidebarViewController.swift:418-431`). **Rename, Pin, Icon & Color… and Duplicate must also exist in the menu bar** (File), because a context command with no menu-bar twin breaks the HIG rule and Help search.
- [small] Drag a page onto an editor inserts `[[Title|p:id]]` (add `.string` with that text next to the private type, accept it in `BitTextView.performDragOperation`, which already handles attachments at `BitTextView+Mac.swift:702`).
- [big] Drag a page out to Finder, Mail, Messages as a `.md` file: an `NSFilePromiseProvider` that runs the existing Markdown export. Makes "data can leave" (PLAN §0.5) physically true. Needs `setDraggingSourceOperationMask(.copy, forLocal: false)`.
- [big] Trash as a sidebar place at the bottom of the list, like Notes' Recently Deleted: reuse `TrashWindowController`'s table as a `ContentController` mode, so the window has one navigation model (today it is a separate window, `AppDelegate.swift:216`). Keep the window as the secondary route or drop it.
- [small] Verify the footer's scroll inset and that the last row is reachable and not painted over by the `New Page` accessory in a real window.

## A3. Editor (page)

**What the HIG and great apps do**
- Text views honor system text services: Find bar (⌘F, ⌘G, ⇧⌘G, ⌘E), Spelling and Grammar, Substitutions (Smart Quotes, Dashes, Text Replacement, Links), Transformations, Speech, Services menu, Look Up (⌃⌘D), Translate, Share in the context menu, Emoji and Symbols (⌃⌘Space).
- Formatting commands live in Format with check marks; a notes app also exposes Insert (table, image, date, divider).
- Writers (Bear, iA Writer, Craft) keep the user's text replacements (omw expands) even in a Markdown editor, because that is typing, not formatting. Smart quotes are a per-app toggle.
- Right-click on a selection shows Format; on a link shows Open and Copy.

**What bit does**
- `BitTextView+Mac.swift:76-112`: plain text, `usesFindBar = true`, incremental search on, every smart substitution off, text replacement off, spell checking on, grammar and Writing Tools off.
- The text view sits in a container document view with the footer (`EditorViewController.swift:8-60`, M1-17). A find bar normally mounts on the text view's enclosing scroll view; **verify ⌘F positions the bar correctly and Find Next scrolls into view**.
- Edit menu is hand-built (`AppDelegate.swift:323-343`): Undo, Redo, Cut, Copy, Paste, Select All, Find submenu with only Find…, Next, Previous. Missing: Delete, Use Selection for Find (⌘E), Jump to Selection (⌘J, but bit uses ⇧⌘J), Spelling and Grammar, Substitutions, Transformations, Speech. AppKit adds Start Dictation and Emoji & Symbols on its own.
- Format menu (`:345-361`) has Bold ⌘B, Italic ⌘I, Link ⌘K, Task ⇧⌘L, properties, fonts, widths. **No check state** (no `validateMenuItem` in `BitTextView+Mac.swift`), no Heading, Code, Quote, Strikethrough, Highlight, lists. Those exist only as slash commands and markdown typing.
- Context menu: system menu plus Korean spelling fixes (`BitTextView+Mac.swift:864-895`). No Format submenu for a selection, unlike the iPhone's (`BitTextView+iOS.swift:886`).
- Undo names: only "Edit Table" and "Delete Table" (`BitTextView+Mac.swift:386`, `:399`); the Edit menu says "Undo Typing" or a bare "Undo" for task toggles and attachment edits.
- Word count: 11 pt tertiary text bottom right (`EditorViewController.swift:50`), not interactive.

**Change**
- [small] Complete the Edit menu with the standard selectors: Delete, Spelling and Grammar (Show Spelling and Grammar ⌘:, Check Document Now ⌘;, Check Spelling While Typing), Substitutions (Show Substitutions, Smart Copy/Paste, Smart Quotes off by default, Smart Dashes off, Text Replacement on, Smart Links off), Transformations (Upper, Lower, Capitalize), Speech. Keep `EditMenuCleaner` for Writing Tools. Use `Use Selection for Find` ⌘E.
- [small] **Turn Text Replacement on** (`isAutomaticTextReplacementEnabled = true`, `BitTextView+Mac.swift:107`). It does not touch markdown semantics and it is the first thing a Mac user notices missing ("omw" does not expand). Test with Korean 2-Set composition and hidden-marker ranges before shipping.
- [small] `validateMenuItem` on the text view for Bold, Italic, Link, Task: check mark when the caret is inside that span, disable on a table or code block. Menu state is the fastest way to make the Format menu feel real.
- [small] Add Format items that already exist as editor commands: Heading 1/2/3 (⌥⌘1/2/3), Strikethrough (⇧⌘X), Code (no key; ⌘E is Use Selection for Find), Quote, Bulleted list, Numbered list, Highlight.
- [big] An **Insert** menu mirroring the slash commands (Page Link, Date, Table, Image or File…, Math, Code Block, Divider, Collection View). Slash commands stay; the menu makes them discoverable and searchable from Help. Wire each to the existing `SlashCommand` handlers.
- [small] Context menu on a selection: add a Format submenu (Bold, Italic, Code, Link to Page, Heading, Task) like M5's iPhone one, inserted after Copy/Paste. Use `menu(for:)` at `:864`.
- [small] Name every undo step: `setActionName` for task toggle ("Toggle Task"), recurring completion ("Complete Task"), attachment insert/delete, link insert, Revert ("Revert to Earlier Version"), property edits, sidebar page moves ("Move Page"; the HIG asks that drops be undoable). Costs one line each; the Edit menu then reads like Notes'.
  After an undo that changes something outside the caret (a task, a table cell), scroll it into view (HIG undo).
- [small] Word count becomes a button: click toggles words, characters, reading time (Korean pages already lead with characters, M2-31). Notes and iA Writer both do this; keep the quiet look.
- [small] A link hover shows the target title in the tooltip (`displaysLinkToolTips`) and the pointing-hand cursor already exists (M5-14).
- Decision for the owner: whether Smart Quotes ever default on. Recommendation: off (the file is markdown), toggle in Edit > Substitutions, remembered.

## A4. Collections, properties and tables

**What the HIG and great apps do**
- Tables: use the stock style (`.inset` or `.plain`), a visible selection, arrow-key row navigation, Return or double-click opens, Space Quick Looks, sortable column headers with the sort indicator, column resize that persists, right-click on a row and on a header.
- Gallery: `NSCollectionView` with selection ring, arrow navigation across the grid, drag out, spring-loaded.
- View switcher: a stock `NSSegmentedControl` in the toolbar of the content, not in the body.
- Inline editors commit on Return/Tab and cancel on Esc; focus ring appears on the field being edited.

**What bit does**
- Collection pane (`CollectionPane+Mac.swift`): `NSSegmentedControl` switcher at `:46` in a bar under the page text, Sort/Filter pop-ups (`BarPopUpButton`, `:797`), New button, table, list (`.inset`), gallery (`NSCollectionViewFlowLayout` `:262`), calendar.
- Table: `selectionHighlightStyle = .none` (`:213`, also `TableView+Mac.swift:50`), `focusRingType = .none` on fields and cells (`:887`, `:1020`, `:1030`). So no row is ever visibly selected; arrow keys and Return have nothing to act on.
- Row open: click the title. Context menu on rows and header exists. Drag a row to a sidebar page or out: not found.
- Inline tables (`TableView+Mac.swift`): a stock `NSTableView` over reserved space; booktabs style; Tab, Return, ⌘↩ and column shortcuts. Quiet and good.
- Properties grid: hover plus button (`PropertiesView+Mac.swift:152`), drag to reorder, 28 pt rows.

**Change**
- [small] Give the collection table, list and gallery a real selected row/card (system selection color, emphasized when key) and arrow-key navigation, Return to open, Space for Quick Look of the first image. Turning `selectionHighlightStyle` back to `.regular` with a transparent background style on the table is the stock way.
- [small] Table column headers: use the stock sort indicator and `tableView(_:sortDescriptorsDidChange:)` behaviors; today sort is custom (`sort=` attribute). Keep the model, show the indicator with `NSTableView.setIndicatorImage`.
- [small] Row context menu: Open, Open in New Window, Duplicate, Copy Link, Move to Trash, same order as the sidebar. Check which of these exist (Open and Move to Trash do).
- [small] Gallery card: drag out the page link, hover highlight is the system's selection style instead of custom.
- [big] Persist column widths per collection view in the view's synced state (already `widths=` for tables); apply to the pane so reopening matches.
- [small] Keep focus rings off in cells that look like text (Notion-like), but show the default ring on stand-alone fields (property value fields, Add Property name field). Today `TableView+Mac.swift:312` uses `.default` once and `.none` elsewhere; make it a rule.

## A5. Journal and Tasks places

**What great apps do**
- Things 3 and Reminders: a list with a selected row you can move through with arrows, Space to toggle, Return to edit, ⌘⌫ to delete, drag to reschedule, context menu with Snooze/Open.
- A journal (Day One, Apple Journal): a continuous column, date headers quiet, a visible "now" anchor, a date picker popover from the toolbar.

**What bit does**
- Tasks (`TasksViewController.swift`): `NSTableView` `.inset`, group rows (Overdue red, Today, Upcoming, No Date) with counts, stock checkbox, title, source page, date in words, ↻ for repeats; 720 pt column (`:262`). Click row opens the page.
- No selection style, no keyboard (no Space to toggle, no arrows), no context menu, no drag. Empty state is two hand-made labels (`:46-60`).
- Journal (`JournalViewController.swift`): view-based table, one text view per day, gap markers (`JournalGapCell`, 40 pt), open-page button on hover at the day's trailing edge (`:334-420`). Go to Date popover with `NSDatePicker .clockAndCalendar` (`MainWindowController.swift:133-160`).
- Day header is a 34 pt-ish bold title in the page font; Mac screenshot `mac-journal-light.png` shows it heavy next to the 17 pt text.

**Change**
- [small] Tasks: selectable rows, arrow keys, Space toggles the checkbox, Return opens the source page, ⌘↩ opens in new window; context menu Open, Open in New Window, Copy Link, plus **Reschedule** (Today, Tomorrow, Next Week, Pick Date…) which writes the date into the line (same path as recurrence). That is the Things 3 feature that makes a Tasks view a daily driver.
- [small] Tasks and Journal type sizes: use text styles instead of ad hoc sizes: group headers `NSFont.preferredFont(forTextStyle: .title3)` (15) in place of `systemFontSize + 2` bold (`TasksViewController.swift:171`), the empty title `.title2` (17) in place of the 20 pt (`:48`). Give the empty state a button ("Open Today"), as the HIG's writing page asks.
- [small] Journal: the open-page icon is only discoverable on hover; also open on double-click of the day title and add "Open Page" to a right-click menu on the header. Add a context menu on a gap marker (Write in this Day, Go to Date…).
- [small] Journal day header at 22 pt semibold (`.title1` on macOS), matching the iPhone's 22 pt (M5-17), not the page H1 size. Mac and iPhone should match.
- [small] Journal scroll position restored per window (the window restores its location but not where in the stream; check).

## A6. Menus and shortcuts

**What the HIG says (menu bar and keyboards)**
- Every app has App, File, Edit, View, Window, Help. Use the standard order and standard shortcuts; never reuse a standard shortcut for something else. Show ellipsis only when more input is needed. Title Case for items, verbs for commands.
- Disable, do not hide, unavailable items. Menu items reflect state with check marks or title changes (Show/Hide Sidebar).
- The Window menu lists windows and has Minimize, Zoom, Fill, Center, Move and Resize, Bring All to Front. Help has a search field.

**What bit does** (`AppDelegate.swift:271-407`)
- App menu: About, Settings… ⌘,, Services, Hide, Hide Others, Show All, Quit. No Check for Updates (not needed), fine.
- File: New Page ⌘N, New Subpage ⌥⌘N, New Collection, New Window ⇧⌘N, Open Quickly… ⌘O, Open in New Window, Close ⌘W, Revert To, three Export items, Export as PDF… ⇧⌘P, Print… ⌘P, Move to Trash (no key).
- View: Toggle Sidebar ⌃⌘S (title never flips to Show Sidebar), Focus Mode (no key, no check shown beyond `item.state`), Trash.
- Go: Back ⌘[, Forward ⌘], Today ⌘T, Previous/Next Day ⌥⌘[ ⌥⌘], Journal ⇧⌘J, Tasks ⇧⌘K, Go to Date… ⇧⌘D, Edit Daily Template.
- Window: Minimize, Zoom only (`:390-394`); `NSApp.windowsMenu` set so the window list appears.
- A **Debug** menu is built in every configuration (`:396-398`), so it ships in the menu bar.
- No Help menu: nothing named `NSApp.helpMenu` (grep found none), so there is no Help search field.

**Change**
- [small] Wrap the Debug menu in `#if DEBUG`. A shipped "Debug > Run Editor Benchmarks" is the one thing that reads as unfinished.
- [small] Add a **Help** menu (`NSApp.helpMenu = menu`): AppKit adds the search field, which finds every menu command. Items: "bit Help" can be a Markdown page opened as a read-only bit page ("Start here" already exists in the seeded vault), "Keyboard Shortcuts" as a page too.
- [small] Window menu: add Bring All to Front (`arrangeInFront:`), keep Minimize and Zoom, check whether macOS 26+ adds Fill, Center and Move & Resize on its own for a resizable window with `windowsMenu` set (I believe it does; verify). Add "Close All" with ⌥⌘W if wanted.
- [small] View: Toggle Sidebar becomes **Show Sidebar / Hide Sidebar** via validation; add **Show Toolbar / Hide Toolbar** ⌥⌘T (`toggleToolbarShown:`) and Customize Toolbar…; Enter Full Screen and the tab items are added by AppKit once the window supports them. Focus Mode gets no key (⌃⌘F is Full Screen) and keeps its check mark.
- [small] File: **Move to Trash ⌘⌫** with validation (see A2), **Rename…** (focuses the title or the sidebar row), **Move To…** (a popover of the page tree, the Mac twin of the iPhone's `MovePageSheet`; today a Mac page can only be moved by dragging in the sidebar), **Duplicate** (⇧⌘S, the HIG's key), **Pin**, **Icon & Color…**, **Share…**, **Open in New Tab**, Close All (⌥⌘W). These match the HIG File list and give every sidebar context command a menu-bar twin.
- [small] Go: add ⌘1 Today, ⌘2 Tasks, ⌘3 Journal as extra key equivalents (Things 3 uses ⌘1 to ⌘5). Keep ⇧⌘J and ⇧⌘K. ⌘T for Today stays (Calendar uses ⌘T for Today); the tab group's own New Tab has no key, which is fine.
- [small] Format > SF Pro and New York already show check marks (`EditorViewController.swift:392`); keep, and put them in a Font submenu so Format fits the HIG's Font and Text layout.
- Conflicts to avoid when adding keys: ⌘E (Use Selection for Find), ⌘J (Jump to Selection), ⌘D (Add Bookmark habit), ⌃⌘F (Full Screen), ⌘1 to ⌘3 free, ⌥⌘1 to ⌥⌘3 free for headings.

## A7. Popovers, sheets, panels, alerts

**What the HIG says**
- Popover: small, anchored to the control that opened it, transient, one task (a date picker, a color list). Never for something long. Sheet: window-modal, slides from the title bar, has Cancel and a default button on the right. Alert: a short title, one sentence, destructive button not default, Cancel with Esc. Panel (HUD or Spotlight style): a launcher with no chrome.

**What bit does**
- Aa popover (`EditorViewController.swift:313-330`, `PagePopovers.swift`): macOS form with trailing labels, font segments drawn in their fonts, width segmented control, share link, counts. Sized by Auto Layout at 20 pt margins (M2-1). Good.
- Icon & Color popover with a swatch grid (M2-4). Go to Date popover with the stock calendar. Property popovers (BitTextKit).
- Open Quickly: borderless `NSPanel`, 640 pt, `NSGlassEffectView`, radius 24 (`QuickOpenController.swift:37-54`, `:134`). Matches Spotlight.
- Print and PDF: one AppKit sheet (`PDFExport.swift`) with Cancel as Esc and a default button (`:122-124`).
- Trash: a titled resizable window, autosaved frame "BitTrash2", min size 420 by 260 (`QuickOpenController.swift:262-266`), restore button default.
- Alerts use `NSAlert` with `beginSheetModal` (`PagePopovers.swift:243`, `QuickOpenController.swift:370`).

**Change**
- [small] Destructive confirmations: Trash has no confirmation (good, it is reversible); Delete Now… in the Trash window should keep its alert, with "Delete" as the destructive button, not default.

## A8. Settings window, About, Dock, Help

**What the HIG says (settings)**
- Settings opens with ⌘, in a window titled with the current pane name; panes are tabs in the toolbar (General, then others) or a sidebar when there are many; changes apply immediately; no Minimize or Zoom; the window remembers the last pane; controls are the stock ones with plain labels.

**What bit does**
- `AppDelegate.swift:199-214`: one `NSHostingController(SyncSettingsView)` 460 pt wide, `styleMask [.titled, .closable]`, title "Settings", a SwiftUI grouped `Form` with three sections: Journal (week start, Edit Daily Template…), Sync (server, Sign Out/Sign In…), Devices (list, Remove) (`SyncSettings.swift:95-151`). Allowed by PLAN (SwiftUI for Settings).
- No panes, no toolbar, no About customization (stock panel, no credits, no icon asset). The PLAN §8 promise of a daily-title language override is **not in Settings** (no `titleFormat` anywhere). No Editor defaults (default font and width for new pages), no appearance, no "Open to" on Mac.
- No Dock menu (`applicationDockMenu` absent), no Handoff `NSUserActivity` on the Mac (iPhone has one for restoration only).
- No asset catalog in the project: no AppIcon, no AccentColor (branding is a separate job, but the About panel and Dock show a blank icon until it lands).

**Change**
- [small] Settings: the HIG allows one pane while there are few options, but the missing options below make it three groups. Use **General** (week start, daily title language, daily template, default font and width for new pages) and **Sync** (account, server, devices) as toolbar panes (`NSTabViewController` with `.toolbar` style hosting the SwiftUI forms), title follows the pane, last pane remembered, Minimize and Zoom already dimmed (`styleMask` has neither). Sort and filter stay in the collection bar, per the HIG.
- [small] Add the missing PLAN §8 setting: **Daily note title**: System / English / 한국어 / Custom format.
- [small] About panel: credits as a tiny RTF ("A personal notes app"), version from the bundle, icon once branding lands. Use `NSApp.orderFrontStandardAboutPanel(options:)`.
- [small] Dock menu (`applicationDockMenu(_:)`): New Page, Today, Open Quickly…. Cheap and expected for a notes app.
- [small] Handoff: `NSUserActivity` per page on the Mac (`isEligibleForHandoff`, page id only), pairs with the iPhone's activity. PLAN D15 wants it; the activity itself costs a few lines.
- [big] Services provided by bit: "New bit Page with Selection" (an `NSServices` entry in Info.plist plus a `servicesProvider`). Optional; fits a notes app well.

## A9. Drag and drop, sharing, Quick Look, Services

**What great apps do**
- Drag a note out and get a file or link; drag an image or file in and get an attachment; drag text between windows; Share menu everywhere (toolbar, context menu, File); Quick Look with Space and a zoom from the thumbnail.

**What bit does**
- In: images and files drop into the editor as attachments (`BitTextView+Mac.swift:702`), text drops work.
- Out: nothing, except the private page type inside the sidebar.
- Quick Look: `QLPreviewPanel` with a one-item data source (`EditorViewController.swift:359-375`, `:685-687`), single image per open; no `previewPanel(_:sourceFrameOnScreenFor:)` so it does not zoom from the thumbnail.
- Share: no `NSSharingServicePicker` anywhere (grep). The Share link setting is inside Aa.
- Services menu is registered, so system Services work on selected text.

**Change**
- [small] Quick Look: implement `previewPanel(_:sourceFrameOnScreenFor:)` and `transitionImageFor` so the panel opens from the image; feed all images of a gallery so Left/Right pages through them.
- [small] Share: toolbar item plus context menu plus File menu (see A1, A2). Offer the Markdown file, the PDF (Typst, already produced by `PDFExport`), and the share link when set.
- [small] Copy Link (`[[Title|p:id]]`) and Copy as Markdown for a page from the sidebar and File menus.
- [big] Drag a page to Finder or Mail as `.md` (file promise), drag an attachment out of a gallery as the original file (`NSDraggingSource` on the attachment click recognizer, `BitTextView+Mac.swift`).
- [small] Paste: confirm pasting an image from the clipboard (screenshot) creates an attachment and that rich text pastes as plain text (override exists).

## A10. Cursors, focus, hover, keyboard navigation

**What the HIG says (pointing devices, keyboards)**
- Arrow by default, I-beam over editable text, pointing hand only over links and plain buttons that look like links; resize cursors on dividers. Hover reveals secondary controls but never hides the only way to do something. Full keyboard navigation: Tab moves between controls, the key-view loop follows reading order, focus rings show on the focused control.

**What bit does**
- Cursors were audited in M5-14 (`Cursors+Mac.swift`), good. Hover-only controls: Properties plus (`PropertiesView+Mac.swift:152`), Journal open-page button (`JournalViewController.swift:420`), table hover plus.
- Focus rings are removed on most custom fields (A4). No `nextKeyView` chain set; sidebar, editor and footer controls use the default loop.
- Esc closes popovers and the Open Quickly panel; check Esc in inline cell editors (table cells have `performKeyEquivalent`, `TableView+Mac.swift:440`).

**Change**
- [small] A hover-only control must also have a menu route: Journal Open Page and the property Add are reachable by context menu (see A5) so keyboard users and trackpad-tap users are not blocked.
- [small] Tab order only needs the editor first after a page opens (`makeFirstResponder(textView)` already does it); nothing to change in the key-view loop.

## A11. Motion, materials and appearance

**What the HIG and great apps do**
- Animations are interruptible, short, and come from the system (popover, sheet, outline expand, selection). Custom animation is a fade or a spring on a small thing, and none on keyboard-driven commands (Open Quickly list, Tab between cells).
- Materials: use `NSGlassEffectView` only for floating panels; windows, sidebars, toolbars take system glass.

**What bit does**
- `NSAnimationContext` used for the journal and a popover close (`JournalViewController.swift:202`, `EditorViewController.swift:322`) and hover fades (`.animator().alphaValue`). Marker fade 120 ms (M1). Checkbox tick has no spring on the Mac.
- Appearance follows the system; `NSApp.appearance` only forced by test flags (`AppDelegate.swift:26-27`).
- Page background is the window background (M1-11), toolbar matches at rest. Correct.

**Change**
- [small] Task tick on the Mac (footer and Tasks): a short scale or a symbol `bounce` on the check, 0.2 s, no sound (PLAN §10 asks for one). Reduce nothing else.
- [small] Journal day open and Go to Date: scroll with the system's animated scroll (`scrollRowToVisible` inside `NSAnimationContext` with 0.25 s) rather than a jump, unless the jump is across many screens.
- [small] Dark mode: flip appearance while running and check the checkbox boxes, calendar chips and gallery cards use semantic colors (`BitLayoutFragment.swift:391` resolves appearance correctly).

---

# PART B: IPHONE

## B1. Navigation and bars

**What the HIG and great apps do**
- Large title on root lists only; push screens have inline titles; the leading side holds only Back; no more than three trailing glass items; a "More" ellipsis menu holds the rest; toolbars at the bottom hold actions (Notes: folder list, search at the bottom, compose trailing).
- Back buttons keep the previous title in the long-press menu.

**What bit does**
- Library: large title "Library", search integrated in the bottom toolbar with compose trailing, an ellipsis (`LibraryViewController.swift:104-131`). Editor: no large title (`EditorViewController.swift:37`), back is minimal, trailing items are ellipsis and Aa, plus day chevrons on daily notes (`:332`).
- Tasks: large title `.always`, nothing trailing (no filter, add or more) (`TasksViewController.swift:28`). Journal: `.never`, only the calendar button.
- `UIApplicationSupportsMultipleScenes` is true; iPad is targeted ("1,2") with no iPad layout work.

**Change**
- [small] Tasks needs a trailing "More" menu: Show Completed (it lingers then leaves), Sort/Group by, New Task (adds `- [ ]` to today's note), Reschedule on rows via swipe. Right now the screen has no actions at all.
- [small] Daily note nav bar: back plus [chevron left, chevron right, Aa, ellipsis] is four trailing items. Move the two day chevrons into the title area as a toolbar pair at the bottom, or keep only prev/next in the ellipsis menu. Stay within three.

## B2. Library

**What great apps do**
- Notes: folders list as a grouped list, a Pinned section, recents as plain rows. Things 3: Inbox/Today/Upcoming as bold rows with counts, list rows tappable edge to edge, drag to reorder, swipe actions.

**What bit does**
- Grouped background, a Recent card row that scrolls sideways (cards with preview), Today row with ring and count, Journal and Tasks rows, Pinned, Pages tree with chevrons (`LibraryViewController.swift:25-135`). Drag to reorder or nest (`dragDelegate`, `dropDelegate`, M2-27). Full swipe trashes with an action sheet "Undo / OK" (`:517-555`).

**Change**
- [small] Replace `showUndoTrash` (`:552`) with `undoManager` registration ("Trash Page") so shake and three-finger swipe undo it, and show no sheet. This is an action sheet that needs a tap to dismiss after a swipe: the least native moment in the app.
- [small] `collectionView(_:performPrimaryActionForItemAt:)` instead of `didSelectItemAt` (`:478-483` region) so Return and trackpad clicks work.
- [small] Register undo for drag moves ("Move Page") and play `.error` notification feedback on the rejected-move path (`:331-346`).
- [small] Drag preview parameters so a dragged page keeps the row's rounded shape.
- [small] Placeholder `Search` becomes "Search Pages"; add recent searches and the `UIContentUnavailableConfiguration.search()` no-results state in the results controller (`Sheets.swift:7-112`).

## B3. Editor and the keyboard bar

**What the HIG and great apps do**
- Keyboard accessory: system-height row, glass, only things that are hard to type; hide when a hardware keyboard is attached; do not cover text. Edit menu: Format inside the stock edit menu. Find via `UIFindInteraction`. Caret and selection are system.

**What bit does**
- `UITextView` on TextKit 2, find interaction enabled (`EditorViewController.swift:106`), format submenu in the edit menu (`BitTextView+iOS.swift:886-901`), keyboard bar of equal 46 pt glass circles pinned to `keyboardLayoutGuide` (`:520-560` region). Tools: `[[`, `#`, task, bold, indent (long-press outdent), photo or file, hide keyboard.
- Haptics: light impact on task tick (`BitTextView+iOS.swift:831`), selection feedback in pickers. No `.success` or `.error` notification feedback anywhere.
- Undo: `setActionName` used for text edits (`:414`).

**Change**
- [small] Bar buttons 46 pt is off the standard 44 pt; use 44 and the system glass button size so the bar matches the system's own keyboard toolbars.
- [small] Hide the keyboard bar when a hardware keyboard is connected (`GCKeyboard`/`UIKeyboardLayoutGuide` height near zero): the shortcuts exist (B7) and the floating row only covers text.
- [small] Notification haptics for outcomes only: `.success` after Copy Link and PDF save, `.error` on an invalid page move. Reuse one generator and call `prepare()`.
- [small] Quick Look zoom from the thumbnail (`previewController(_:transitionViewFor:)`) and one controller across all images of a gallery (`EditorViewController.swift:835-840`).
- [small] Accept image and file drops via `UITextDropDelegate`, iPhone included for Split View and iPad later.
- [small] Aa sheet: set `largestUndimmedDetentIdentifier` to the fit detent so the page stays visible and live while font and width change (`Sheets.swift:315-321`).

## B4. Collections, Journal and Tasks screens

**What great apps do**
- Photos and Reminders: lists with selection fade on return, Menu-based sort and filter, sections with headers, swipe to act.

**What bit does**
- Collection screen is the page: text on top, stock segmented tabs, rows (`CollectionViewController.swift`), a bottom toolbar with Sort, Filter, view menu, New (`:402-432`), More and Aa trailing (`:432-456`). Tasks: inset-grouped list with prominent headers (`TasksViewController.swift:71`), checkbox, source line, red date. Journal: one text view per day with a calendar sheet.
- Haptic on the Tasks check (`:166`).

**Change**
- [small] Tasks rows: leading swipe **Reschedule** (Tomorrow, Next Week), trailing swipe Open; add the same to the context menu so no gesture is the only path.
- [small] Context menus on collection rows and tiles, Tasks rows, Journal day headers and search results use one shared `PageActions.menu` (Pin, Move, Share, Trash), one submenu level, destructive last. Today only the Library and Recent cards have the full menu.
- [small] Header text: "Overdue" in system red is right; keep the rest label color. Drop the date's weekday duplication ("Monday, November 2, Nov 2" on the second line of `iphone-tasks-light.png`): the second line should be either the page name or the long date, not both.

## B5. Sheets

**What the HIG says (sheets)**
- A sheet is for a focused task that differs from the context; every sheet has an obvious exit (Done or Close), supports detents, and shows a grabber on resizable ones; Done goes trailing and is the prominent button.

**What bit does**
- `FittingSheet` custom detent of exact height plus `.large()` (`Sheets.swift:296-322`), `.medium()/.large()` for Move and Icon, Done as `.close`/`.done` with `.prominent` style in places (`TableEditor.swift:30-38`, `PDFExport.swift:56-59`).

**Change**
- [small] Audit Done position and style in every sheet: Done trailing and prominent, Cancel leading, only where there is something to cancel (`PropertiesViews.swift:584-587`, `JournalViewController.swift:693-699`).
- [small] `isModalInPresentation` only on sheets with unsaved input (share slug).
- [small] Elevation: sheets use semantic backgrounds so they lift in dark mode; check `Sheets.swift` for fixed `.systemBackground` mismatches.

## B6. Menus and context menus

**What great apps do**
- Pull-down for sort and filter; context menus with a preview of the real thing; one submenu level; no icons-only menus without titles; destructive last in its own inline section.

**What bit does**
- `PageActions.menu` (`Sheets.swift:112-151`): Pin, New Subpage, Move…, Icon & Color…, Export as Markdown, Trash; the editor's ellipsis merges Find in Page, Add Property, Turn into Collection, Print or Export…, Revert To into the same menu. `UIDeferredMenuElement.uncached` used.

**Change**
- [small] Split the editor ellipsis into sections: page (Pin, New Subpage, Move, Icon), content (Find in Page, Add Property, Turn into Collection), share (Share, Print or Export, Revert To), destructive. Today it is one long run of 12 items.
- [small] Add **Share** (the system share sheet with the Markdown file and the link) next to Export as Markdown, using `UIActivityViewController` as a menu item; Copy Link with a "Copied" label flip and `.success` haptic.

## B7. Hardware keyboard

**What the HIG says (keyboards)**
- Apps declare shortcuts through the menu system so the Command-hold panel shows them, group by category, use `discoverabilityTitle`; Return activates, arrows move, Esc dismisses; do not override system shortcuts.

**What bit does**
- Only `keyCommands`: ⌘K Link, ⇧⌘L Task, Tab and Shift-Tab with priority, and completion arrows (`BitTextView+iOS.swift:688-704`). `AppDelegate` builds no menu (`buildMenu` absent).
- ⌘F comes from the find interaction; ⌘B and ⌘I are not bound on iPhone though the Mac has them (Format menu).

**Change**
- [small] Add ⌘B, ⌘I, ⌘N (New Page), ⌘O (Search), ⌘T (Today), ⌘, (Settings) and Esc to close sheets; `discoverabilityTitle` on all.
- [big] `buildMenu(with:)` with File, Edit, Format, Go to mirror the Mac menu, so iPad later and an iPhone on a keyboard get a real menu bar and the Command-hold panel. Reuse the same titles and shortcuts as `MainMenu`.
- [small] Tab stays priority only inside the editor (needed); do not set priority elsewhere.

## B8. Feedback: haptics, motion, undo, empty states

**What great apps do**
- Selection haptic on picking a value, impact on a snap, notification on an outcome, nothing on plain buttons. Undo via shake and three-finger swipe with named steps. Symbol effects for state change. No spinner for local loads.

**What bit does**
- Light impact on task ticks, selection in pickers, no symbol effects (`contentTransition`/`symbolEffect` not found), a custom 0.2 s photo fade (M5-15). Empty states stock.

**Change**
- [small] Task tick: `.symbolEffect(.replace)` on circle to checkmark (or a bounce) with the light impact; same on Due today rows.
- [small] Named undo steps for task toggle, trash, move, attachment insert ("Undo Trash Page").
- [small] Copy and export outcomes: button title flips to "Copied" for a second with `.success`.
- [small] View switching Table/List/Gallery: cross dissolve only, no slide.

---

# PART C: CROSS-CUTTING

- **UI copy (both apps).** Title Case on menu items and buttons; verbs on actions ("Move to Trash", not "Trash" on iPhone swipe title `LibraryViewController.swift:531`, where the swipe button says "Trash": fine for width, menu says "Move to Trash").
  Replace "OK" and "Undo/OK" sheets; wrap raw errors (`NSAlert(error:)` at `PDFExport.swift:249`, `QuickOpenController.swift:428`) in one plain sentence: "Couldn't export. Try again." No middle dots found in the strings I read; keep it that way (the Tasks second line on iPhone uses a comma, good).
- **Branding.** No asset catalog, so no app icon or accent color asset. The Fable branding job covers it; the design pass should wait for the icon before final screenshots.
- **Private APIs.** I found nothing in this audit that needs one. The two hand-built workarounds (the zero-height `SoftEdgeAccessory`, the footer geometry reporter `onCellGeometry`) should first be tried against public 27 SDK API (scroll pocket, safe area). If a private hook is still better, guard with `responds(to:)` and a feature flag, and name it in PLAN.

---

# TOP 30 FOR THE DESIGN PASS (ranked)

1. [small] Mac Edit menu: Spelling and Grammar, Substitutions, Transformations, Speech, Delete, Use Selection for Find; **Text Replacement on** (A3).
2. [small] Mac File menu parity: Rename…, Move To… (popover of the tree), Duplicate (⇧⌘S), Pin, Icon & Color…, Share…, Move to Trash (⌘⌫, validated) (A6, A2).
3. [small] Mac menu bar housekeeping: Debug menu under `#if DEBUG`, a Help menu with search, Bring All to Front, Show/Hide Sidebar and Toolbar labels (A6).
4. [small] Mac **Share** toolbar item plus Share in File and the sidebar menu: Markdown file, PDF, link (A1, A9).
5. [small] Mac sidebar keyboard: Return renames, Delete trashes, type-to-select, collapsible Pinned and Pages headers (A2).
6. [small] Mac Tasks and collection table, list, gallery: visible selected row, arrows, Return, Space, context menu (A4, A5).
7. [small] Mac toolbar: New Page item, Day as a toolbar group, tooltips with keys, personalization with palette extras (A1).
8. [small] Mac window: `tabbingMode = .automatic`, `contentMinSize`, `fullScreenPrimary`, verify full screen and tiling (A1).
9. [small] Mac sidebar context menu cut to three groups, plus Duplicate, Copy Link, Share, Open in New Tab (A2).
10. [small] Mac Format: check marks on Bold, Italic, Link, Task; Heading, Strikethrough, Code, Quote, list items; Format submenu in the text context menu (A3).
11. [small] Name every undo step on both platforms (Toggle Task, Complete Task, Insert Image, Move Page) and scroll to what an undo changed (A3, B8).
12. [small] iPhone: trash through `UndoManager` instead of the Undo/OK action sheet (B2).
13. [small] Tasks **Reschedule** (Today, Tomorrow, Next Week, Pick Date) in Mac menus and iPhone swipes and menus (A5, B4).
14. [small] iPhone Tasks screen actions (More menu, New Task, Show Completed); daily note nav bar down to three trailing items (B1).
15. [small] Mac Settings as toolbar panes (General, Sync) plus the missing daily-title language and default font and width (A8).
16. [small] iPhone hardware keyboard: ⌘B, ⌘I, ⌘N, ⌘O, ⌘T, Esc, `discoverabilityTitle`; hide the keyboard bar when a keyboard is attached (B7, B3).
17. [small] Mac Dock menu (New Page, Today, Open Quickly), Handoff `NSUserActivity`, About credits (A8).
18. [small] Quick Look zoom from the thumbnail and paging through a gallery, Mac and iPhone (A9, B3).
19. [small] iPhone feedback: 44 pt bar buttons, `.success` and `.error` haptics, symbol effect on the task tick, "Copied" flip (B3, B8).
20. [small] Mac journal: 22 pt day header like the iPhone, an Open Page route besides hover, header and gap context menus (A5).
21. [small] iPhone: one shared page context menu on collection rows, Tasks, search results; sectioned editor ellipsis (B4, B6).
22. [small] Mac type styles: `preferredFont(forTextStyle:)` for Tasks headers and empty states; empty states get a button (A5).
23. [small] iPhone Aa sheet keeps the page live (`largestUndimmedDetentIdentifier`); audit Done and Cancel placement in every sheet (B3, B5).
24. [small] iPhone search: "Search Pages", recent searches, no-results state; `performPrimaryAction` for Return (B2).
25. [small] Mac word count as a toggling button: words, characters, reading time (A3).
26. [small] Verify in a real window: find bar inside the container document view, the sidebar footer's scroll inset, the focus-ring rule (A3, A2, A10).
27. [small] Mac task tick bounce and animated scroll for Go to Date; nothing animated on keyboard actions (A11).
28. [big] Mac **Insert** menu mirroring slash commands (Table, Image, Date, Math, Divider, Collection View) (A3).
29. [big] Drag a page out as a `.md` file promise; drop a page into text as a link (A2, A9).
30. [big] iPhone `buildMenu(with:)` menu bar mirroring the Mac menus (iPad-ready); optional Trash as a sidebar place on the Mac (B7, A2).
