# M6 plan: Collections 2

Branch `m6` from `m5` (= `main` at 949813c). PLAN §21 "M6 · Collections 2". The lead's working decisions, proposed as
M6-n; they go into PLAN §15g when the milestone closes. Two Opus agents build it:

- **m6-a** (Mac + model): the BitKit model and tests for every item below, the server whitelist, then the Mac UI.
- **m6-b** (iPhone): editable embeds (2-9) first, then the iPhone UI for every item once m6-a's model commit lands.

## Format rules for everything below

- Storage stays markdown; properties are page fields; views and schema stay whole synced JSON fields (M4-6).
- Old stored data reads as before (M4/M5 views, filters and schemas decode unchanged). Decoding is lenient per element:
  a filter with an op this build doesn't know is skipped on its own, never the whole list.
- Anything the M5 server would **reject** (a new page kind, a new property type) is gated on a server feature listed by
  `GET /api/health`, and never reaches a server without it. A rejected op is dropped by the client (M2-11), and it may carry
  a coalesced body edit, so this is a data-loss rule, not a nicety. Until the Worker is deployed (needs the owner's OK),
  those pages and values stay on the device and go up once the feature appears.

## Items and proposed decisions

**M6-1 Named views (2-6).** `CollectionView` gets a `name`. A stored view list where views carry names is authoritative
(a deleted kind stays deleted); a list stored without names (M4/M5) is still completed with one default view per kind
(M5-7). Several views of one kind; New View (pick a kind), Rename, Duplicate ("<name> copy"), Delete (never the last
view), reorder by drag where the platform's control allows it. `bit-view view=` names a view id; a kind name still
resolves to the first view of that kind. Which view you look at stays per device (M4-6). Tabs scroll sideways when there
are more than three (iPhone); the Mac switcher stays stock and moves extra views into an overflow menu if they don't fit.

**M6-2 Group by (2-4).** Per view, `group: <property key>` for a select, multi-select or checkbox column. Groups: a
select's options in order, then values that aren't options, then "No <Property>"; a multi-select row appears in each
of its groups; a checkbox gives Checked / Unchecked. Sections in table, list and gallery (calendar ignores grouping).
Each header shows the group's name and row count; groups fold, and which are folded is per device. Sort applies within
groups. New in a group's header starts the row with that group's value.

**M6-3 Filters (2-5).** The view gets `match: all | any` (default all). Ops by type:
text, URL and Title: contains, does not contain, is, is not, is empty, is not empty;
number: =, ≠, <, >, ≤, ≥, is empty, is not empty;
date: is, before, after (a date), and relative: today, this week (Settings ▸ Journal's week start), past (before today),
next 7 days (today through today + 7), overdue (before today and the row isn't done, by M5-2's rules: a log row is never
overdue), is empty, is not empty;
select: is, is not, is empty, is not empty; multi-select: contains, does not contain, is empty, is not empty;
checkbox: checked, unchecked; page link: contains (a page), is empty, is not empty.
Relative dates are evaluated against today at query time (the day-aware observation rolls over at midnight).
A new row starts from the filters' values (M4-6) only when the view matches all.
Mac: a stock `NSPredicateEditor` in a popover (Finder's smart-folder editor, with All/Any as its compound row);
iPhone: a stock inset-grouped sheet, one row per filter with menus for property, op and value, plus All/Any.

**M6-4 Row templates (2-7).** One template page per collection: `kind: template`, parent the collection, id derived
from the collection id (UUIDv5, like the daily template, so two devices make the same page). Never a row, never in
the tree, search, Tasks, the journal or exports of rows. New starts a row from it: its text after the title line, its
properties as defaults (filter or group values win), its icon; the row's own title starts empty with the caret there.
Edit Row Template… in the collection's menu (both apps) opens it like any page; Remove Row Template deletes it. A
collection moved to the Trash takes its template along (same subtree).

**M6-5 Page-link property (2-8).** A new type `page` ("Page Link"): the value is an array of `[[Title|p:id]]` strings
(several pages allowed), shown with each id's current title, a click or tap opens the page. Links from properties go
into the link index, so the target's backlinks list the page (labelled with the property's name where the footer has
room). No rollups. Editing: page completion as for `[[` (Mac: a token field with the completion panel; iPhone: a
search sheet). Front matter export writes `"[[Title]]"` per value. Server: type `page` behind feature `pageLinks`.

**M6-6 Tags (3-3).** A multi-select property named Tags (any case) holds the page's tags, next to inline `#tags`; both
count as the page's tags. Search: `#tag` finds pages with the inline tag or the property value; `#` alone (Open Quickly,
iPhone search) lists every tag with its page count: that list is the tags list. A click or tap on an inline `#tag` opens
that search. The Tags property's options suggest every known tag. Tags stay out of the sidebar and the Library tree
(Q25, M4-25). Front matter `tags:` becomes the Tags property.

**M6-7 Front matter import (3-5).** `FrontMatter` in BitKit: a YAML subset (scalars, quoted strings, inline `[a, b]`
and block `- a` lists, booleans, numbers, ISO dates and date-times); anything it can't read becomes a text property,
never an error. Types inferred: list → multi-select, bool → checkbox, number → number, ISO date → date,
http(s) → URL, `[[…]]` → page link when the title resolves, else text. `title:` is used when the body has no title line;
`aliases:` → the aliases property, `tags:` → Tags. Into a collection, names match its columns (any case) and are read
as the column's type (M4-24). Used for dropped and pasted `.md` files (both apps), Mac File ▸ Import Markdown…, iPhone
Library ⋯ ▸ Import Markdown… (the Files picker, several files), and later M8's API. Exporting a page and importing the
file again gives the same properties (test).

**M6-8 Saved searches (8-3).** A saved search is a page of kind `search`: its title is the name, the query a new synced
field `query`. Top level only, kept out of the Pages tree: the Mac sidebar gets a Searches section between Pinned and
Pages (like Mail's Smart Mailboxes), the iPhone Library a Searches section. Opening one shows the live results (Mac: a
place in the window like Tasks, a stock table with title, path and snippet, in the back/forward history and window
restoration; iPhone: a results screen, state-restored). Save Search from the search UI (Open Quickly on the Mac, the
search field on iPhone); Rename, Edit Query, Pin, Move to Trash from the item's menu. Queries are the search's own
syntax (words, `#tags`). Server: kind `search` and field `query` behind feature `searches`.

**M6-9 Editable embeds on iPhone (2-9).** A `bit-view` block on iPhone shows the collection screen's own cells
(the table grid, the list rows, the gallery tiles) and edits in place as that screen does; the row cap stays (6 rows,
then "N more", which opens the collection).

## Out of scope

Formulas, relations beyond page links, rollups (Q33); tags in the sidebar (Q25); Spotlight, Shortcuts, App Intents.
