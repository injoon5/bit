# M6 results (Collections 2), 2026-11-30

Machine: macOS 27.3, Xcode 27.3 beta 2, iPhone 17 Simulator (iOS 27.3).
Branch `m6` (from `m5` = `main` at 949813c): 14 commits plus merges, from `m6-a` (BitKit model, server whitelist, Mac UI; Opus)
and `m6-b` (iPhone UI and editable embeds; Opus). The lead's plan: [plan.md](../archive/plans/m6-plan.md). Per-platform reports with every detail:
[results-mac.md](results-mac.md), [results-iphone.md](results-iphone.md). Decisions M6-1…M6-18 are in PLAN §15g.
Screenshots: [screenshots/](screenshots/) (Mac ones are drawn in-app, `-BitSnapshot`, so stock segmented controls, push buttons
and the predicate editor's popups don't show; those were checked by logs: `-BitShow collectionbar`, `-BitShow filters:<view>`).

## How to rerun

```sh
xcodegen && (cd Packages/BitKit && swift test)          # 63 tests (9 new)
bit -BitDatabase /tmp/x.sqlite -BitSeed YES -BitSeedM6 YES -BitBackground YES -BitPage Bookshelf     # views, groups, page links, template, tags, searches
bit -BitDatabase /tmp/c.sqlite -BitSeed YES -BitSeedCollection 500 -BitBench collection -BitCollectionKind table -BitQuitAfterBench YES
```
The new `-BitShow` hooks for each M6 surface are in [tools/README.md](../../tools/README.md).

## Features

| Item | Mac | iPhone |
|---|---|---|
| **2-6 Named views** (M6-1) | One segment per view (symbol + name) as many as fit, the rest in the views menu with New View ▸ kind, Rename, Duplicate, Delete, Move Left/Right; also View ▸ Collection View | Tabs scroll sideways past three; New View, Rename, Duplicate, Reorder Views (stock edit list), Delete. [views](screenshots/iphone-views-light.png) |
| **2-4 Group by** (M6-2) | Group pull-down; group rows in the table, section headers in list and gallery: fold, count, +. [table](screenshots/mac-group-table-light.png), [gallery](screenshots/mac-group-gallery-dark.png) | Group menu; headers with counts in table, list and gallery; fold; + per group. [table](screenshots/iphone-tablegroups-light.png), [gallery](screenshots/iphone-gallerygroups-dark.png) |
| **2-5 Filters** (M6-3) | Stock `NSPredicateEditor` in a popover, All/Any, exactly the ops for each type; "2 Filters" in the accent when on. [filters](screenshots/mac-filters-light.png) | Inset-grouped sheet: property, condition, value per row, All/Any, saves as you go. [filters](screenshots/iphone-filters-light.png) |
| **2-7 Row templates** (M6-4) | Edit Row Template… / Remove Row Template; New, a group's +, a calendar day start from it. [template](screenshots/mac-row-template-light.png) | Same, from the collection's menu |
| **2-8 Page-link property** (M6-5) | Token field with title completion; token menu ▸ Open; backlinks say "<Property> property". [page link](screenshots/mac-page-link-light.png), [backlinks](screenshots/mac-backlinks-light.png) | Links in cells and the grid open on tap; Edit Links… is a page search sheet. [page link](screenshots/iphone-pagelink-light.png) |
| **2-9 Editable embeds** (M6-9) | (already editable since M4) | A `bit-view` block is the collection screen's own cells, editing in place, 6 rows then "N more"; its title menu picks the view. [embed](screenshots/iphone-embed-light.png) |
| **3-3 Tags** (M6-6) | `#` in Open Quickly lists every tag with counts; a click on an inline `#tag` searches it. [tags](screenshots/mac-tags-quickopen-light-popover.png) | `#` in the Library search lists tags; a tap on `#tag` searches it. [tags](screenshots/iphone-tags-light.png) |
| **3-5 Front matter import** (M6-7) | Sidebar and editor drops, pastes, File ▸ Import Markdown… | Library ⋯ ▸ Import Markdown…, pastes and drops in a page. [import](screenshots/iphone-import-light.png) |
| **8-3 Saved searches** (M6-8) | Searches section between Pinned and Pages; results are a place (stock table: Name, Location, Text), live, in history and restoration; Save Search in Open Quickly (⌘S). [results](screenshots/mac-saved-search-light.png) | Searches section in the Library; Save Search as the results' first row; live results screen, restored. [searches](screenshots/iphone-searches-light.png), [results](screenshots/iphone-savedsearch-light.png) |

## Before / after

| | M5 | M6 |
|---|---|---|
| Views | One of each kind, fixed | Named, any number of each kind, rename, duplicate, delete, reorder |
| Rows | Sorted and filtered | + grouped by a select, multi-select or checkbox, folding per device |
| Filters | is / is not / empty / checked, all must match | Per-type ops, relative dates (today, this week, past, next 7 days, overdue), numbers compared, All or Any |
| New row | Empty, filter values | From the collection's template, then filter and group values |
| Properties | 7 types | + Page Link (links show in backlinks) |
| Tags | Inline `#tags`, search only | + a Tags property counted the same; a tags list in search; tags are clickable |
| Markdown in | `.md` dropped as text or a page (M5-26) | Front matter becomes properties; Import Markdown… on both apps |
| Search | Typed each time | Saved searches in the sidebar and Library |
| iPhone embeds | A read-only compact view | The collection screen's cells, editable |

## Benchmarks

Mac, Release, after both agents finished (machine load ~3.4, the owner's apps running; nothing of mine).

| | M5 | **M6** |
|---|---|---|
| Typing p50, Latin / Korean / structural (3 runs) | 3.0–3.1 / 2.5–2.8 / 3.1–3.6 | **2.8–2.9 / 2.3–2.4 / 3.0–3.2** |
| Long note scroll: p99, dropped, height changes | 1.01 ms, 0 of 1,032, 0 | **1.15 ms, 0 of 1,032, 0** |
| 500-row table: open, p50 / p99, dropped, fetch | 279 ms, 3.1 / 10.1, 4, 22 ms | **305 ms, 2.8 / 8.7, 4 of 357, 21 ms** |
| 500-row table grouped, Any filters: open | — | 294–306 ms (m6-a) |
| 500-row list / gallery / calendar: open | 138 / 509 / 105 ms | **141 / 519 / 123–133 ms** |
| Journal, 366 days: open, scroll p99, dropped | 56 ms, 5.2 ms, 0 | **56 ms, 4.4 ms, 0 of 1,921** |

The table opens about 5–10% slower than M5's figure; m6-a measured the M6 base build under the same conditions at
270–298 ms, so most of the gap is the day's machine, and two real costs it found were removed (the view switcher measuring
itself per try, ~10 ms; list group headers forcing variable row heights).

iPhone (Simulator, alternating with the `m6` base build on the same store; the M5 report's ~80 / ~110 / ~90 ms were launched
straight into the collection, so the base column is the like-for-like reference):

| 500 rows, open | Base | M6 | M6 grouped |
|---|---|---|---|
| Table | 358–375 ms | 230–315 ms | 230–282 ms |
| List | 172–197 ms | 139–168 ms | 155–180 ms |
| Gallery | 165–195 ms | 146–149 ms | 142–158 ms |

A page with two embedded 500-row collections: scroll work per step 2.9 → 1.7 ms (p50), 1–2 dropped steps before and after; the
first editor open 238–338 → 253–339 ms (noise), a second open ~20 ms slower (real controls in the table block instead of labels).

## App size

| | M5 | M6 |
|---|---|---|
| Mac app | 56 MB | **59 MB** |
| iPhone app (Simulator build) | 56 MB | **59 MB** |

## Risks

- **The Worker isn't deployed yet** (needs your OK): page-link values and saved searches stay on the device that made them,
  held in the outbox, never sent to the M5 server (it would reject the op, and a rejected op is dropped with whatever body edit
  coalesced into it). A sync test covers the hold and the release.
- **Mixed builds**: an M5 build reading an M6 view list drops all of a view's filters when one has a new op, and if it then edits
  that view it writes it back without names, match and group. Your iPhone runs M5 (profile until 2026-12-07); update it and the
  Mac together. It wasn't connected today.
- Mac table: Tags pills can run past the table's right edge when a cell holds two long tags (seen in the grouped screenshot).
  Goes into M7's UX pass.
- iPhone `.md` paste and drop use the text view's paste delegate rather than the shared `importMarkdownFiles` callback the Mac
  added; both end in the same `MarkdownImport.run`. Drag and drop on iPhone couldn't be exercised by the automation.
- In-app Mac snapshots still miss stock controls (Screen Time shield).

## Decisions (PLAN §15g)

M6-1…M6-9 as planned; M6-10…M6-18 from the agents (empty groups hidden; constant template body; Mac view reorder by menu; page
links in a stock token field; saved searches as `Place.page`; front matter settings only from files with an `id:`; `.md` dropped into
a page becomes a subpage with a link; `#tag` matches nested tags; blocks in a page don't group; the iPhone filter sheet saves as you
go; a tap on `#tag` searches).

## Next

M7, Editor and links (PLAN §21): heading links and link previews, image width and captions, gallery reorder, a Mac split view,
revision diffs, branded share-page previews, and a UX pass alongside.
