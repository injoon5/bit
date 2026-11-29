# Round 6: the packages half

This round covers every finding in [checks/check-packages.md](checks/check-packages.md), plus apps #1, #2, #4 and #26 from [checks/check-apps.md](checks/check-apps.md). Each item was checked against the code after round 5 (`01405c9`).

## Tally

- Package findings: 22 fixed, 3 already fixed by round 5 (#1, #2, #4).
- App items: 3 fixed (#1, #4, #26), 1 already fixed (#2).

## Package findings

| # | Status | What changed |
|---|---|---|
| 1 | already fixed | `CollectionView.columns(_:)` is used by HTMLRenderer, the Mac pane and the iPhone collection screen. `RendererTests.shareColumnsFollowSchemaOrder` pins it. |
| 2 | already fixed | `engine` is internal. `BitTextView` has `theme`, `setPage(font:width:)` (the width is optional), `titleAccessoryHeight`, and `document`/`stats` under `@_spi(Checks)`. The doc comments are corrected, and no app sets `engine.*`. |
| 3 | fixed | One `BlobRef` in Blobs.swift: `source(_:)`, `sha(of:)` (64 lowercase hex), `shas(in:)` and `isImage(mime:)`. It is used by `addBlob`, HTMLRenderer, the collection row image, `PageText.attachments`, `AttachmentServices` and `ShareService`. |
| 4 | already fixed | `CollectionEmbed.parse(_:fenceAt:in:)` is shared by the editor and `RenderPage`. |
| 5 | fixed | The probe API moved to `BitTextKit/Checks+Mac.swift` (`@_spi(Checks)`): the pane's `probeCursors`, `hitProbes`, `HitProbe` and `recording`; the properties grid's `showForScreenshot` and `probeCursors`; and `CheckableTable`. The parts these read became internal. The reorder screenshot now calls the drag's own `liftRow` and `placeGhost(_:at:from:)`, so the copied ghost placement is gone. |
| 6 | fixed (bug) | Added `BlockKind.isCode`, `BlockKind.isProse` and `InlineStyle.notProse`. Spelling (`EditorEngine.isProseLine`/`isProse`), mentions and previews use them. Word count, stats and search forms now skip every code line. |
| 7 | fixed | `Dialect.footnoteRanges(in:)`. Refs, definitions and the span pattern share one `[^id]` pattern. The styler's regex is gone. |
| 8 | fixed (bug) | The agenda's dated rows, `CollectionQuery.byDay` (calendar, dated lists, share pages) and `DateQuery` all check with `LineParser.isISODate`. |
| 9 | fixed | The test target no longer depends on GRDB. |
| 10 | fixed | The engine owns `BitTextLayoutDelegate`. It updates `attachmentWidth` in `containerWidth`'s `didSet` and `attachmentMaxHeight` on a theme change. The view no longer writes them, and the 680/416 literals are gone. |
| 11 | fixed | `LineStyle.visiblePieces(_:)` (public, in MarkdownTypes.swift) is used by the Typst and HTML renderers and by `TableCellText`. `RenderPage.pieces` is removed. |
| 12 | fixed | `RevisionFields.encode` and `RevisionFields.decode` sit in PageFields.swift and use the same millisecond time helpers. `opPayloadsKeepTheirShape` now also pins the revision op's five fields. |
| 13 | fixed | `AttachmentInsert` decides a bare line from the parsed block: blank, or a bullet, task, ordered or quote line with nothing after `contentStart`. |
| 14 | fixed in the packages | Added `CollectionRow.symbol`, used by the Mac pane (list, gallery) and the calendar. The attachment chip uses `PageText.untitled`; the pane title uses `displayTitle`. |
| 15 | fixed | Seed and Demo use `CollectionEmbed.markdown`, `SampleDocuments.Titles.sample` and `PrintTemplate.….rawValue`. |
| 16 | fixed | `TableLook.rules(rows:rowHeight:width:hair:)` and `TableLook.chevronLayout(text:chevron:rightAligned:)`. The Mac and iPhone keep only their fill and draw calls. |
| 17 | fixed | `Store.starterStatus()`. |
| 18 | fixed | `purgeTrash(olderThan:)` has no default. |
| 19 | fixed | `formatDate` parses with `DailyNotes.date(fromISO:)` on `DailyNotes.calendar`. One internal `quotedString` replaces `TypstRenderer.quoted` and `MarkdownExporter.yamlString`. |
| 20 | fixed | `Store.afterTitle` and `DailyNotes.body` use `PageText.splitTitle`. |
| 21 | fixed | Added `DailyNotes.iso(year:month:day:)` and `DailyNotes.parts(ofISO:)`, used by `MonthGrid`. `containing` falls back to today's month, not January 2026. |
| 22 | fixed | `PageSummary.init(_ page:)`. |
| 23 | fixed | `resetToSnapshot` is inlined as `setLastSeq(0)` in the engine, with the reason. `lastSeq` reads through `meta()`. `ShareSync.metaPrefix`. |
| 24 | fixed | `taskGroups(today:)` is internal (`outbox()` and `agenda(_:today:)` already were). The Korean counts test moved to `KoreanTests`. SyncSocket's stray `public`s are gone. |
| 25 | fixed | `PropType.hasOptions` is used at all 7 sites. The unreachable `CollectionSupport.view(_:in:)` fallback is removed (`switchView` reads `ctx.views`), and `CollectionContext(pageId:schema:views:)` is internal, so every context comes from `complete(_:)`. |

## App items

| # | Status | What changed |
|---|---|---|
| 1 | fixed | `BlobRef` (with pkg #3). `AttachmentServices.sha` is removed, and `AttachmentServices` and `ShareService` call `BlobRef`. |
| 2 | already fixed | Round 5 did this: the apps use `setPage(font:)`, `titleAccessoryHeight` and `theme` on `BitTextView`. |
| 4 | fixed | `Revision.Reason`, a `RawRepresentable` struct with `edit`, `conflict`, `sync` and `restore` (unknown reasons from other devices still load). It is used by `addRevision`, `keepRevision`, the merge path, `RevisionLabels.detail` (edited in place) and the conflict revision in `PageSession`. |
| 26 | fixed | `EditorMetrics.textMargin` (24 on the Mac, 20 on the iPhone) is read by both `BitTextView`s, `BitLook.textMargin` and the Mac journal day's inset. |

## Bugs fixed

- **Share-page column order (pkg #1).** Already fixed in round 5: share pages list columns in schema order.
- **Share pages and `bit-view` fences (pkg #4).** Already fixed in round 5: share pages read the fence by the editor's rule.
- **Code fences in counts and search (pkg #6).** Word count, stats (characters, the Korean/English lead, 원고지) and the search index no longer count or index the lines inside a code fence. Test: `KoreanTests.koreanNormalizationAndCounts`, which gained a code-fence block.
- **Real ISO dates only (pkg #8).** Only real ISO dates reach the agenda, the calendar and dated lists. Before, any 10 characters did, such as a text column retyped to Date. Test: `CollectionTests.onlyISODatesReachTheCalendar`.

## Changes beyond the listed bugs (flag if unwanted)

- **Middle dots.** The Aa sheet's stats line (`PageText.Stats.detail`) and the Revert To detail (`RevisionLabels.detail`) now join their parts with ", " instead of " · ".
- **Stricter blob check.** `BlobRef.sha(of:)` requires lowercase hex. The app's old check required only 64 characters. bit never writes anything else.
- **Attachment geometry.**
  - The layout delegate now follows a theme change's attachment height, which was stale before.
  - Tiny width changes (≤ 0.5 pt) now reach the engine without a restyle. Before, they reached the delegate only.
- **Bare-line edge cases.** The parser decides a bare line instead of the regex. Two cases now differ: a quote indented by 4 or more spaces is no longer bare (the parser treats it as text), and ordered numbers of 10+ digits are not list items.

## Left alone, on purpose

- **The preview still shows display-math lines.** `PageText.preview` uses `isProse` but keeps `.math` and `.mathLine` lines, as before. Dropping them would change Recent cards, collection previews and the share page's `og:description`, which is not a listed bug. Say if previews should become prose-only.
- **Old copies in the app folders.** The app copies of `r.icon ?? "doc.text"` (iOS CollectionViewController ×3, PropertiesViews ×1) can now be `r.symbol`. The literal "Untitled" (apps #21) belongs to the other agent's half; I stayed out of that code.

## Verification

- `swift test` (BitKit): 52 tests pass (51 before). There is 1 new test, and 1 test moved and extended. Goldens are unchanged.
- `xcodegen`, then the BitMac Debug build and the BitiOS Debug build (iPhone 17 Simulator destination): both succeed.
- I ran the Mac app on a scratch store with `-BitBackground YES`:
  - `-BitBench open,scroll`: the heights match `bench-before.txt` (42205.5), and the scroll sweep has p95 0.85 ms with no dropped frames.
  - `-BitShow cursors` and `-BitShow hits` log the pane and properties probes.
  - The `-BitShow propreorder` snapshot shows the lifted row over the gap.
