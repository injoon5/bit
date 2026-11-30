# M7 plan: Editor and links

Branch `m7` from `m6`. PLAN §21 "M7 · Editor and links". The lead's working decisions, proposed as M7-n; they go into
PLAN §15h when the milestone closes. Two Opus agents build it:

- **m7-a** (Mac + model): the BitKit model and tests for every item, the share-page and server pieces, then the Mac UI.
- **m7-b** (iPhone): the iPhone UI for every item once m7-a's model commit lands; first the pieces that need no new model.

## Format rules

Storage stays markdown, and every new syntax degrades to plain, readable markdown in other editors (Obsidian reads it the
same way where Obsidian has the feature). Old notes read as before, with one exception: an image line followed directly by
a line that is wholly emphasized (`*…*`) now reads as that image's caption (M7-3). Share pages and print follow the editor (M0-1). Anything the M6 server would reject is gated on a
server feature (research/m6/plan.md, "Format rules").

## Items and proposed decisions

**M7-1 Heading links (4-2).** `[[Title › Heading|p:id#Heading]]`: the target gains `#` and the heading's text as
written (NFC, any case on lookup, the first heading with that text wins; no slugs, so renaming a heading breaks only
links that name it, and then the link opens the page's top). The label defaults to "Title › Heading" (a link inside
the same page: "Heading", target `p:<own id>#Heading`). Completion: typing `#` after a page in `[[` (or `[[#` for this
page) lists that page's headings, fuzzy. Opening scrolls to the heading and puts the caret at its start. Backlinks and
the link index ignore the anchor (the page is the target). HTML share pages link to `#<slug>` anchors on headings;
Typst print keeps the label as text. Export writes `[Title › Heading](Title.md#heading)`.

**M7-2 Link previews (11-4).** Mac: hovering a page link for ~0.5 s shows a stock `NSPopover` (transient, no arrow
jumping) with the linked page's start (title, properties line, the first ~12 lines rendered by the editor's own styler,
read-only, at the heading for a heading link); moving away closes it; ⌘-click / click still opens. iPhone: touch and
hold a link shows the system context-menu preview of the page (a read-only editor) and the actions Open and
Copy Link; a tap opens as now.

**M7-3 Image width and caption (6-4, M4-21).** Width: `![name|320](blob:…)`, points of the column, Obsidian's syntax
(`|320` or `|320x200`, height ignored: the aspect stays). Drag a corner handle (Mac: on hover; iPhone: on selection
of the image) to resize; it snaps to 25 / 50 / 75 / 100 % of the column and to the original width; double-click resets.
Caption: a line directly after an image line that is wholly emphasized (`*A caption*`) is that image's caption: drawn
centered, secondary color, small, under the image; typing on the image line's end and pressing Return offers it
(Caption in the image's menu inserts `*Caption*` and selects it). A gallery's caption applies to the gallery.
Print (Typst `figure` caption, width) and share pages (`<figure>`, `<figcaption>`, width) follow.

**M7-4 Reorder a gallery (6-5).** Drag an image inside a gallery (consecutive image lines) to reorder; drag it out
onto another gallery or between lines to move it (one undoable text edit: the line moves). Mac: drag from the image
with a drop indicator between cells; iPhone: touch and hold to lift, then drag (UIKit drag interaction, flocking for
several selected images is skipped).

**M7-5 Split view on the Mac (11-2).** View ▸ Split View (and the page menu's Open in Split View, ⌥-click a link or
sidebar row): the window's content becomes two editors side by side (a stock `NSSplitView`, vertical divider),
each with its own page, history and Aa; the focused one drives the toolbar, title and sidebar selection. Close Split
View keeps the focused page. Window restoration keeps both. Not on iPhone.

**M7-6 Revision diff (9-2).** Picking a version in Revert To (Mac File menu, iPhone ⋯ menu, M2-9) no longer restores
at once: it shows what changed between that version and the current text, a paragraph diff (the merge's own line LCS),
removed lines struck through in red, added ones in green, unchanged runs folded ("12 unchanged lines"), read-only, with
Revert (Mac: a sheet with Cancel and Revert; iPhone: a sheet with Cancel and Restore). Restoring goes through the
existing path (M2-9: the replaced text is kept as "Before reverting").

**M7-7 Link previews, final (10-2).** Share pages get the brand favicon (SVG and a 32 px PNG), an `apple-touch-icon`
(180 px), and an `og:image`: the page's first image when it has one, else a 1200 × 630 card with the page title in the
bit look (rendered on the device by the share renderer at upload, PNG, stored with the share like its images). The
Worker serves `/favicon.ico`, `/favicon.svg`, `/apple-touch-icon.png` as static assets. **Needs a Worker deploy** (the
owner's OK).

**M7-8 UX pass (6-6), iOS polish (§20.7) and M6 follow-ups alongside.** Follow-ups: Mac collection table cells whose
Tags pills run past the table's right edge (clip or wrap inside the column); the iPhone's `.md` paste and drop go through
the shared `BitTextViewCallbacks.importMarkdownFiles` like the Mac's. Each agent audits its platform's editor surfaces touched by
M7 (links, images, galleries, revisions) against the HIG and research/design-pass/native.md, and fixes what's small.

## Out of scope

Graph view; Spotlight, Shortcuts, App Intents; image editing beyond width (no crop).
