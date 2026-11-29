# M4 results (collections, properties, share links), 2026-11-29

Machine: macOS 27.3, Xcode 27.3 beta 2, Swift 6.4.4, typst 0.15.1, wrangler 4.169.0, iPhone 17 Simulator (iOS 27.3).
Branch `m4` (from `m3`). Decisions M4-1…M4-18 are in PLAN §15e; the M5 plan is PLAN §20.
Screenshots: [screenshots/](screenshots/).

## How to rerun

```sh
xcodegen && Packages/TypstKit/build-xcframework.sh      # the Rust side changed (SVG): rerun it once
cd Packages/BitKit && swift test                        # 30 tests
# A seeded scratch store with a Bookshelf collection, a page with properties, a bit-view page:
bit.app/Contents/MacOS/bit -BitDatabase /tmp/x.sqlite -BitSeed YES -BitBackground YES -BitPage Bookshelf [-BitCollectionKind gallery]
# 500 rows: open, scroll sweep, sort + filter, fetch
bit -BitDatabase /tmp/b.sqlite -BitSeed YES -BitSeedCollection 500 -BitBackground YES -BitBench collection -BitCollectionKind table -BitQuitAfterBench YES
# Share end to end on wrangler dev (scratch vault): share a page without clicks
bit -BitDatabase /tmp/x.sqlite -BitServer http://127.0.0.1:8787 -BitDevSignIn YES -BitSharePage "도쿄:live"
```

## Part 1: M3 follow-ups

| Item | Result |
|---|---|
| iPhone tables, edit in place (your todo) | Done (M4-1). Tap a cell: a field over it with the value selected; Return goes to the next cell, Tab/⇧Tab on a hardware keyboard too, Tab past the end adds a row; each cell commit is one undoable text edit of one line, written to storage directly (no `replace(_:withText:)`, M3-10). The header row opens the sheet. Bug found and fixed: when the field resigned, UIKit's focus system made the text view first responder and revealed the title's `#`. [after a cell edit](screenshots/iphone-table-after-cell-edit.png) |
| Quiet-machine typing benchmark | Not run quiet (your "later"). A busy-machine run is below |
| iPhone images | Photo picker insert driven in the Simulator (two photos → a gallery; [screenshot](screenshots/iphone-photo-picker-insert.png)). Paste wasn't driven: the Simulator's pasteboard syncs with your Mac's clipboard, which I don't touch; paste shares the picker's storage path. **Download on another device: done** — the Mac uploaded 4 images to a scratch vault on `wrangler dev`, the iPhone Simulator signed into it, synced, and downloaded all 4 on first view ([screenshot](screenshots/iphone-properties-images-synced.png)) |
| Your mid-session notes | Photo/file button in the keyboard bar ([menu](screenshots/iphone-keyboard-attach-menu.png)); 4 gallery cards a row on the Mac; table scrollers under the bottom rule; iPhone collections design + structure audit; view tabs on iPhone; "Add text…" for empty collection text |

## M4 features

**Properties (M4-3…M4-5).**
- Seven types; values carry their type; a synced field per key (`props.<key>`), so two devices editing different properties never collide.
- The Q-E grid under the title, native on both: Mac uses the same stock cells as the collection table ([dark](screenshots/mac-properties-dark.png), [light](screenshots/mac-properties-light.png)); iPhone uses fields, menu buttons, the date sheet and checkboxes ([screenshot](screenshots/iphone-properties-images-synced.png)).
- The label's menu renames, retypes or removes; Add Property (hover on Mac, a quiet row on iPhone).
- YAML front matter export by name, in column order.

**Collections (M4-6…M4-9).**
- Mac: rows under the page's text with a quiet toolbar. [Table](screenshots/mac-collection-table-dark.png) ([light](screenshots/mac-collection-table-light.png)), [List](screenshots/mac-collection-list-dark.png), [Gallery](screenshots/mac-collection-gallery-dark.png) ([light](screenshots/mac-collection-gallery-light.png)).
- iPhone: its own screen with view tabs. [Table](screenshots/iphone-collection-tabs-table-light.png) ([dark](screenshots/iphone-collection-table-dark.png)), [List](screenshots/iphone-collection-tabs-list-light.png), [Gallery](screenshots/iphone-collection-gallery-dark.png).
- `bit-view` blocks inside pages: [Mac](screenshots/mac-bitview-gallery-dark.png) ([light](screenshots/mac-bitview-gallery-light.png)), [iPhone](screenshots/iphone-bitview-gallery-dark.png).
- Sort (any property, name, created, edited) and Filter (per type) are stock menus; New Collection in File (Mac) and on the compose button's menu (iPhone); Turn into Collection / Page.

**Share links (M4-10…M4-12).**
- Aa ▸ Share: Off / Snapshot / Live, the link, Copy, Share (iPhone), Edit (your own slug), Update (snapshots). [iPhone sheet](screenshots/iphone-aa-share-live.png).
- **The share page with images** (scratch vault on `wrangler dev`): [a page with properties and 4 images](screenshots/share-page-dark.png), [a page with a collection gallery](screenshots/share-collection-light.png).
- Image blobs are copied to the share's own path and removed with it; the Worker never parses markdown.

**Server (deployed with your OK).** On bit.ij5.dev: share routes, public `/s/<slug>` (noindex, CSP, no Access), share GC in the hourly alarm, `features` lists `props`, `collections`, `shares`. Checked live: `/s/*` answers from the Worker (no Access redirect); `/api/auth` still redirects to Access; share writes need a device token (401).

## M4 before / after

| | M3 | M4 |
|---|---|---|
| Page metadata | Aa settings only | Typed properties, a grid under the title, front matter |
| Page with children | A tree | Also a collection: table / list / gallery, sort, filter, inline values |
| iPhone table cells | A sheet for every edit | Edit in place; the sheet for structure |
| Sharing | — | Off / Snapshot / Live links with images |
| iPhone gallery (during M4) | [before the audit](screenshots/before-iphone-gallery.png) | [after](screenshots/iphone-collection-gallery-dark.png) |

## Tests (30, all passing)

New ones (each covers new M4 code, so none could pass before it):
- `propsArePerKeyLastWriterWins`: two devices, different keys, the same key, a removal, a third device from the snapshot.
- `schemaChangeAgainstARowEdit`: rename + retype + option against value edits.
- `HTMLRendererTests` (2): the print structure on the English and Korean samples, escaping, images, a bit-view.
- `shareLifecycle` (FakeVault with the Worker's share rules): live upload with a missing image, edits, a taken slug, a custom slug, Off elsewhere + GC, Off here.

## Benchmarks

Mac, Release, the same machine as M3 (busy: Simulator running).

| | M2 | M3 | **M4** |
|---|---|---|---|
| Typing p50, Latin / Korean / structural (4 runs) | 4.0 / 3.5 / 4.4 busy; 2.7–2.8 / 2.3–2.5 quiet | 4.0 / 3.5 / 4.4 busy | **2.8–3.4 / 2.4–2.8 / 3.1–3.5** busy |
| Scroll, long note: p99, dropped, height changes | – | 1.6 ms, 0, 0 | **1.27 ms, 0 of 1,032, 0** |
| TextKit 1 fallbacks | 0 | 0 | **0** |

**A collection with 500 rows:**

| | Mac table | Mac list | Mac gallery | iPhone table | iPhone list | iPhone gallery |
|---|---|---|---|---|---|---|
| Open to laid out / appeared | 270–330 ms | 150 ms | 540 ms | 247 ms | 94 ms | 230 ms |
| Scroll sweep p50 / p99 | 3.1 / 8.5–10.4 ms | 0.6 / 2.0 ms | 0.3 / 2.1 ms | – | – | – |
| Dropped (of a full sweep) | 2–4 of 357 | 0 | 0 | – | – | – |

Sort + filter of 500 rows: 2.4 ms. Fetching the rows on a change: 53 → **22 ms** (preview cache, M4-16).

## App size

| | M3 | M4 |
|---|---|---|
| Mac app | 55 MB (binary 28 MB) | **56 MB** (binary 28.8 MB) |
| iPhone app | 55 MB | **55–56 MB** (binary 28.7 MB) |

The difference is `typst-svg` (math on share pages).

## Risks

- **The Mac table at 500 rows** drops a few frames in a fast sweep (p99 ~9–10 ms against an 8.3 ms budget). Each row has stock controls (pop-ups, token fields). The list and gallery are fine.
- **The Mac gallery opens in ~540 ms at 500 rows** (NSCollectionView lays out every card inside the page's scroll view).
- **Live shares upload from every device that changes the page** (the last upload wins; contents are the same text). With several devices, a share may upload twice.
- **Share images are copies** (R2 storage counts twice for shared images); removed with the share.
- **A slug you choose is guessable.** The sheet says so.
- **Loose-page properties are in name order**, with no manual ordering yet.
- **Your iPhone still runs M3** (not reinstalled this session; the free profile expires about 2026-12-06). It ignores the new fields; per-field sync keeps them intact when it edits a page.
- The Mac legacy keychain and the 7-day profile, as in M3.

## Design changes and why

- **iPhone collections are their own screen** (stock large title, view tabs, toolbar), not rows under the text as on the Mac: rows are reused cells (scales to hundreds), and it's what Notion's iPhone app does too (your call: keep it, add visible tabs).
- **Gallery = Photos/Books-style tiles** on iPhone (thumbnail, then title and properties), after cards that were mostly empty boxes.
- **No underlined titles in iPhone tables**: a tap opens the page, as in any list.
- **Share pages use system fonts**, not web fonts: nothing is loaded from elsewhere (CSP `default-src 'none'`), and Apple devices still get SF / New York.
- **Table scrollers** moved under the bottom rule (your note).

## Not done yet

- **UX fixes on both apps (your todo, PLAN §20.6):** the I-beam cursor over a collection's title and toolbar (and other overlays on the text), and places that look clickable but don't respond.

- The quiet-machine typing benchmark (your "later").
- Image paste on the iPhone (shares the picker's path; not driven, to keep your clipboard untouched).
- Your device checks: collections, share sheet, and table edit in place on the real iPhone.
