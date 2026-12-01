# Design review: bit's glow-up

Fable 5.2, branch `design` (from `perf` at f73a225). Input: the 200 screenshots ([shots.md](shots.md)), the second
pass ([second-pass.md](second-pass.md), S-1 to S-35), the open items of the rendering audit
(`research/perf/rendering-audit.md` §3.2 and §4), and the code behind each screen. Shot names below are files in
[shots/](shots/) without `.png`; `*` stands for light and dark.

This file has three parts: what I found (D-1 to D-33), the plan (who builds what), and, appended when the work is
done, the results.

Sizes are as in the audit: **H** hard (mine), **I** intermediate and **E** easy (Opus, briefs in
[briefs/](briefs/)).

## 1. Findings

### 1.1 The link copy component

| # | What you see | Where | Why it reads badly |
|---|---|---|---|
| D-1 | Mac: Copy in the Aa popover does nothing you can see. The same for File ▸ Copy Page Link, the sidebar's and a collection row's Copy Page Link [shot `mac-aa-*`] | `PagePopovers.swift:218`, `PageShare.swift:17`, `CollectionPane+Mac.swift:921` | A copy is invisible by nature, so the control has to say it happened. Nothing does |
| D-2 | iPhone: the copy glyph swaps to a checkmark with no transition; its target is 22 pt wide. ⋯ ▸ Copy Share Link and a link preview's Copy Page Link only buzz [shot `ios-aa-*`] | `PageSettingsSheet.swift:102-118`, `:240`, `Sheets.swift:138`, `PageHost.swift:53` | A swap with no motion looks like a redraw; a buzz alone is missed with the phone on a desk |
| D-3 | The link itself is the quietest thing in its row: small gray text, truncated in the middle, next to two push buttons (Mac) or a glyph (iPhone) | same | The link is what you came for. It should be the control |

### 1.2 Tasks

| # | What you see | Where | Why |
|---|---|---|---|
| D-4 | Mac: 44 pt rows of two lines, in a 720 pt column; the due date sits at the column's far edge, up to 640 pt from its title; 13 tasks fill an 820 pt window [shot `mac-tasks-*`] | `TasksViewController.swift:180-183`, `TaskCell` | The same tasks in today's footer are one 24 pt line each (`mac-today-*`): two designs for one thing, and the page made for tasks is the heavier one |
| D-5 | iPhone: inset-grouped cards on gray, every row 61 pt with "Journal, Nov 18" under the title; seven tasks a screen [shot `ios-tasks-*`] | `TasksViewController.swift:33`, `:76-103` | It is Settings' list style. A task list is text: Reminders and Notes both use a plain list |
| D-6 | Every row of the Today group says "Today"; every Overdue row repeats what the red header says in gray words ("Journal,") before the date | both cells | The group already says it |
| D-7 | The second pass's S-4 to S-9: the source label written twice with two rules, a selected row's red date on blue, the empty state's line running off a narrow pane, one line against three, counts on one platform, a growing dictionary of buttons | see S-4 to S-9 | All real; all inside the two files the redesign rewrites |
| D-8 | A task can't be written here. Mac New Task and the iPhone's + leave for today's note | `MainWindowController.swift:464`, iPhone `:170` | The fastest list is the one you add to in place |
| D-9 | Ticking: the Mac's stock checkbox (not the editor's box, six lines above in `mac-today-*`); nothing else moves until the row leaves a second later. iPhone: the box springs, the title just turns gray | `TaskCell.box`, `BitMotion.tick` | The tick is the one moment in this screen that should feel like something |

### 1.3 The editor's optical details

Measured on `mac-elements-1-light-wide` and `ios-elements-2-light` (2x and 3x pixels over the scale).

| # | What you see | Where | Cause |
|---|---|---|---|
| D-10 | A list has three text edges: after a bullet the text starts 20 pt in, after "1." 26 pt, after a checkbox 35 pt. The checkbox stands 20 pt from its text. "Nested number" starts 10 pt right of "Nested once" | `MarkdownStyler.swift:436-455`, `EditorMetrics` slots | Each marker has its own slot, the task's as wide as `- [x] ` in the body font. The audit's 4.1 |
| D-11 | The quote bar is close to invisible in light, is cut into one piece per line with 8 pt gaps, and a nested quote shows `>` as text [shot `mac-elements-2-*`, `ios-elements-3-*`] | `BitLayoutFragment.swift:101-106` | `separatorColor`, drawn per line, 2 pt short at each end; `.quote` has no depth. The audit's 4.3 and #15 |
| D-12 | Date chips touch the word before them ("task" and the chip share an edge), and two chips swallow the "and" between them. In dark the fill almost vanishes. They read as ISO (`2026-12-04`) while Tasks and the footer say "Friday" [shot `ios-elements-2-*`, `mac-elements-2-dark-wide`] | `BitLayoutFragment.swift:134-136`, `MarkdownStyler.attributes` | The fill reaches 4 pt past the glyphs without reserving it; 12 % accent in both appearances. The audit's 4.4 |
| D-13 | A code block: square corners, both fences always showing (the bottom one cut in half by the block's edge), the first line tight under the fence, nothing between the block and what follows [shot `mac-elements-2-*`] | `MarkdownStyler.swift:457-461`, `BitLayoutFragment.swift:94-100` | The audit's 4.5 |
| D-14 | A callout is a plain quote with `[!tip]` as text. `==highlight==`, `~~strike~~` and `[web link](https://…)` show their source [shot `ios-elements-2-*`] | no case in the styler or `LineParser` | Print and share pages render all four |
| D-15 | A rule (`---`) is 1 pt at a half pixel: two gray pixels at 1x, uneven at 2x | `BitLayoutFragment.swift:107-112` | |
| D-16 | Headings 4, 5 and 6 are the same line [shot `mac-elements-1-*`, `ios-elements-2-*`] | `EditorTheme.size`, `.weight` | Level 4 and deeper all get the body size, semibold |
| D-17 | A small dot at the left edge under an image, under an embed, and above a footnote's number [shot `mac-elements-3-light-wide` at 625, 924; `mac-elements-4-dark-wide`] | AppKit's spelling marks | It is a spelling mark on text the styler hides (0.01 pt wide), gray-orange here because the window was inactive, red in an active one. My own note from the rendering track |
| D-18 | A footnote's definition: its number floats a third of a line above the text it starts [shot `mac-elements-4-dark-wide`] | `MarkdownStyler.styleRuleAndFootnotes` | The reference's raised style is reused for the definition |
| D-19 | An unchecked box's stroke is 1.3 pt at a fractional y, so its top and bottom edges have different weights at 2x | `EditorMetrics.taskBox`, `ListMarks.drawTaskBox` | Not snapped to pixels. The audit's 4.1 |
| D-20 | A selection across an image, table or embed shows nothing on the block | `MarkdownStyler.swift:110-135` | The audit's #12, still open |

Vertical alignment of marks is good already: the checkbox's center is within half a point of the cap-height middle
beside Latin and of Hangul's middle beside Korean (measured on both lines of `mac-elements-1-light-wide`). The
problem the owner sees as "not aligned" is horizontal: the gap and the three edges.

### 1.4 The gallery (bookshelf) cards

| # | What you see | Where | Why |
|---|---|---|---|
| D-21 | Mac: a flat gray box with a 1 pt border; a card with no image shows three lines at the top of an empty 112 pt area; title and properties inside the box [shot `mac-collection-gallery-*`] | `GalleryCard`, `CardView` (`CollectionPane+Mac.swift:1325-1461`) | It looks like a placeholder for a card |
| D-22 | iPhone: a gray tile with a 14 pt page glyph and gray text; title and properties under it [shot `ios-collection-gallery-*`] | `CardCell` (`CollectionCells.swift:371-470`) | Better, but the tile is still a gray box. And the two platforms have two anatomies (title inside, title below) |
| D-23 | Nothing answers the pointer or the finger: no hover, no press; selection is an accent border | same | A shelf of things you pick up should feel like it |

### 1.5 Chips, pills and values outside the editor

| # | What you see | Where | Size |
|---|---|---|---|
| D-24 | Mac tags in tables and the properties grid are saturated blue blocks with 3 pt corners at the full text size; the iPhone's are pale capsules with black text. A tag cut by the column edge ends mid-letter [shot `mac-collection-table-*`, `mac-properties-*`, `ios-properties-*`] | `ValueCell+Mac.swift`, `CollectionCells.swift`, `PropertiesViews.swift` | I |
| D-25 | Mac: a page-link value is a solid blue stock token with a chevron [shot `mac-properties-dark-wide`] | `ValueCell+Mac.swift` | I |
| D-26 | Dates in tables, lists and the properties grid are ISO (`2026-10-02`); a list row's right-hand "Dec 1, 2026" is the changed date with nothing saying so [shot `mac-collection-table-*`, `mac-collection-list-*`, `ios-properties-*`] | value formatting | E |
| D-27 | Mac table: a row's name is a glyph, bold and underlined at once [shot `mac-collection-table-*`] | `TableView`'s title cell | E |
| D-28 | iPhone calendar: six week rows of about 74 pt each, nearly all of it empty, with the chosen day's rows and New Page under the floating toolbar [shot `ios-collection-calendar-*`] | `CollectionCalendar.swift:43` | I |

### 1.6 Everything else

The second pass's S-1 to S-35 stand as written; I checked each against its shot and the code. S-20 is fixed. S-11
(opaque sheets) is `asks`'s. S-4 to S-9 are in my Tasks rewrite. S-25 (weekday names) stays as it is: each platform
does what its Calendar does. The rest go to the Opus batches below, with these additions:

| # | What you see | Where | Size |
|---|---|---|---|
| D-29 | Unlinked Mentions show a table row's pipes (S-31) and a "Link" push button per row that outweighs the mention [shot `mac-properties-*`, `ios-properties-*`] | `PageFooterView` both | E |
| D-30 | iPhone: a table cell being edited moves the table 20 pt right [shot `ios-table-cell-edit-light`] | `TableView+iOS.swift` | I |
| D-31 | iPhone: a blank journal day on an empty store is an empty band [shot `ios-journal-empty-*`] | `JournalViewController.swift` | E |
| D-32 | iPhone search: Save Search is a full-width card above the results, larger than any result [shot `ios-search-*`] | `SearchResultsViewController.swift` | E |
| D-33 | Mac list view: rows have no hover or selection state in the shots, and the glyph starts 22 pt right of the column's edge, so the list lines up with neither the title nor the view bar [shot `mac-collection-list-*`] | `CollectionPane+Mac.swift` list rows | E [check, needs an active window] |

Screens I looked at and would leave alone: the Mac sidebar apart from S-1 to S-3, Open Quickly's list, the link
preview, the Aa popover's layout, Settings on both, the journal on both, the Mac calendar, Trash, the saved-search
table, the revision diff's rows, the iPhone Library. They are stock, quiet and consistent. The soft edge at the top
and bottom of the Mac sidebar is the system's scroll edge effect, not a bug.

## 2. Plan

One rule decides who builds what: **the editor's text system and the five things the owner called out are mine**
(`MarkdownStyler`, `BitLayoutFragment`, `EditorTheme`, `EditorEngine`, `LineParser`, both Tasks screens, the gallery
cards, the link copy). **Opus gets everything else**, in two batches by platform, so no two agents edit one file.
The Opus batches must not touch the files named above; three items that need them wait for `design` to merge
(listed at the end).

### 2.1 Mine (H), in build order

**H-1. Editor marks: one text edge, a real quote bar, chips with room** (D-10, D-11, D-12, D-13, D-15, D-19).
- Lists: one indent, `round(1.75 em)` (28 pt Mac, 30 pt iPhone), for bullets, numbers and tasks; nesting adds the
  same. Marks end a fixed `round(0.5 em)` before the text: the bullet's center at `indent − gap − radius`, the
  numeral right-aligned with tabular figures so 9. and 10. share an edge, the checkbox's right edge at
  `indent − gap`. The task marker's characters are set at 0.72 em so `- [ ] ` fits the slot in both states
  (nothing reflows when the caret arrives).
- Checkbox: origin snapped to device pixels, stroke 1.5 pt, continuous corners.
- Quote: one bar per run of quote lines, 3 pt, tertiary label color, round ends; a second bar and a second indent
  for `> >` (the parser gets a depth).
- Chips: 5 pt reserved on each side by kerning, the fill inside it; dark fill 18 %; tabular digits. Dates read in
  words ("Fri, Dec 4", "Today") with the ISO text shown at the caret, as inline math does it.
- Code block: 8 pt corners on the run's outer corners, fence lines hidden to padding when the caret is outside
  (same height, no reflow), the language as a small label top right, 0.5 em after the block.
- Rule: one device pixel on a pixel boundary.
- Proof: `-BitSnapshot` of "Markdown elements" before and after at both sizes, light and dark, Latin and Korean;
  the typing, caret and scroll benches (Mac) and `pagescroll` (iPhone) against today's numbers.

**H-2. Callouts, highlight, strike, web links in the editor** (D-14), and headings 4 to 6 (D-16), the footnote
definition (D-18).
- Callout: a quote whose first line is `[!kind] Title`: the bar in the kind's system color, a tint behind the run
  (8 %, dark 12 %), the kind's SF Symbol in place of `[!kind]`, the title semibold; source at the caret.
- `==x==`: yellow at 30 % (dark 40 %), 3 pt corners. `~~x~~`: struck, secondary. `[text](url)`: the text as a link
  with the URL hidden until the caret arrives; a click or tap opens it.
- Tests for the parser additions (each fails without its change).

**H-3. The stray spelling dot** (D-17): AppKit's spelling state never lands on hidden text
(`setSpellingState(_:range:)` filtered by the styler's hidden ranges). Proof: `mac-elements-3` and `-4` retaken in
a real window.

**H-4. Tasks, both apps** (D-4 to D-9, S-4 to S-9). One row design, the editor's own:
- One line per task: the editor's checkbox, the title, then on the right the source page (quiet, truncates first)
  and the date (tabular, red when overdue). No date in Today's group. Mac rows 28 pt in the editor's 680 pt column;
  iPhone a plain list on the page's background, 44 pt rows, the source as a second small line only when it says
  something (a page or a collection, not "Journal").
- A New Task row at the top: type, Return adds it to today's note and stays for the next one.
- Headers: the group's name and count, small, sticking while you scroll; Overdue in red.
- The tick: the box fills and its check draws (a shape layer's stroke), the title strikes through left to right,
  then the row leaves as today. Mac hover shows a reschedule button at the row's end.
- One shared source-label rule in `Apps/Shared` (S-4).

**H-5. The link copy component** (D-1 to D-3). The link becomes the control: a capsule showing the link with a
link glyph; click or tap anywhere copies. On copy the glyph draws into a checkmark, the text slides to "Copied",
a tint sweeps across the capsule, then it settles back. Commands with no control of their own (File ▸ Copy Page
Link, row menus, the iPhone's ⋯ and link preview) show a small glass pill over the window saying what was copied,
with the same glyph. Both platforms.

**H-6. Gallery cards** (D-21 to D-23). One anatomy on both platforms: a tile with the title and properties under
it. A page with no image gets a tile that is the page in small: its own font, its title, its first lines fading
out at the bottom, on the page's color with a soft shadow. With an image, the image fills the tile. The Mac card
lifts and tilts a few degrees toward the pointer with a moving highlight; the iPhone card presses in under the
finger.

**If time allows:** the selection tint over blocks (D-20).

### 2.2 Opus, batch A: Mac ([briefs/batch-a-mac.md](briefs/batch-a-mac.md))

S-1, S-2, S-3 (sidebar); S-10 (resizable diff sheet); S-12, S-13, S-14 (Open Quickly, after `asks`); S-15, S-16
(swatches); S-24 (calendar hover); S-32, S-33 (table and value cells); S-34, S-35 (filter editor); D-24 and D-25
(one pill for tags and page links); D-26 (dates in words, with the shared formatter); D-27 (the name cell); D-29
(mentions, with the shared snippet fix S-31); D-33 (list rows); the audit's #18 and #21 checked and fixed if still
there.

### 2.3 Opus, batch B: iPhone ([briefs/batch-b-iphone.md](briefs/batch-b-iphone.md))

S-17, S-18, S-19 (Library); S-21, S-22, S-23, S-26, S-27 (collection screen); S-28, S-29, S-30 (properties grid);
D-24 on the iPhone (the same pill); D-26 on the iPhone (uses batch A's shared formatter, or adds it if A hasn't
landed); D-28 (calendar); D-29 on the iPhone; D-30 (table cell edit); D-31 (blank journal day); D-32 (Save
Search).

### 2.4 Waiting for `design` to merge

- The page footers' task rows (Due today, on both platforms) should take H-4's row. `asks` is changing the footers
  now (the 30-row cap), so I leave them.
- The audit's perf-only leftovers (caret and typing restyle skips, image pipeline, paragraph style cache, the
  500-row table): the later Opus batch, as the brief says.
- Retaking the Mac shots in an active window.
