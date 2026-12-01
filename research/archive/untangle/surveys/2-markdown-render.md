# Survey 2: Markdown, Render, Export, Text, Samples (+ ParserTests, HTMLRendererTests, KoreanTests)

All paths relative to the repo root. BitKit sources are under `Packages/BitKit/Sources/BitKit/`, shortened below to `BK/`.

## 1. Map

**Markdown/**
- `BK/Markdown/MarkdownTypes.swift`: the parse vocabulary. `BlockKind` (blank, paragraph, heading, bullet, ordered, task, quote, codeFence, code, tableRow, tableDelimiter, tableAttributes, mathFence, math, mathLine, image), `InlineStyle` (an OptionSet: strong, emphasis, code, link, date, tag, embed, math), `StyleRun{range, style, payload}`, `MarkerKind`, `HiddenMarker{range, kind, revealRange}`, `LineStyle{block, isTitle, contentStart, runs, markers}`, `BlockState`, and the `UTF16Text` protocol, which NSString and [UInt16] conform to. Used everywhere in BitKit and BitTextKit.
- `BK/Markdown/LineParser.swift`: `LineParser.parse(_ line:[UInt16], state:, isFirstLine:) -> (LineStyle, BlockState)` and `LineParser.inline(_:) -> LineStyle` for table cells. It also has internal helpers (`isAlnum`, `isLetter`, `isDigit`, `isWhitespace`, `headingMarker`, `imageLine`, `isTableDelimiter`, `dateEnd`) and the code-unit table `enum A`. Outside callers: `MarkdownDocument`, `PageText.title` (`parse`), `TypstRenderer`, `HTMLRenderer`, `SlashCommands`, BitTextKit `TableCells.swift:17` (`inline`). BitTextKit has its own copy of `isAlnum` (`LineParserAccess`).
- `BK/Markdown/MarkdownDocument.swift`: the incremental document. `init(text: some UTF16Text)`, `init(_ String)`, `lineIndex(containing:)`, `lineIndices(touching:)`, `applyEdit(replacing:newLength:in:) -> Range<Int>`, `absoluteRuns` (dead), `absoluteMarkers` (EditorEngine:566), and `HiddenMarker.isRevealed(by:)`. Callers: EditorEngine, the styler, PageText, Store+M5, the exporter, both renderers, and tests.
- `BK/Markdown/EditCommands.swift`: `TextEdit`, `CompletionTrigger`, and `EditCommands`, a set of pure editor commands: `newline`, `indent(outdent:)`, `deleteBackward`, `toggleTask(text:document:line:today:)` and `toggleTask(in body:line:today:)`, `repeatingDate`, `taskLine` (dead), `wrap`, `link`, `makeTask`, `cycleHeading`, `snapCaret`, `tapCaret`, `completionTrigger`. Callers: `BitTextView+Mac/+iOS`, `EditorEngine.completionTrigger`, `Store.toggleTask` (Store.swift:258), `PageText.index` (`repeatingDate`), and `AppServices`/the apps (`CompletionTrigger`, `TextEdit`).
- `BK/Markdown/PipeTable.swift`: `PipeTable` (parse/markdown/attributeLine/displayOrder/effectiveType/normalize), `TableBlock`, `MarkdownDocument.tableBlocks(in:)` (EditorEngine:250), and `tableBlock(containingLine:in:)` (dead). Users: the table views on both platforms, CollectionPane+Mac, Apps/iOS/TableEditor.
- `BK/Markdown/Recurrence.swift`: `Recurrence.parse(after:) -> (Recurrence, length)?`, `next(after:today:calendar:)`, `label`. Callers: EditCommands.repeatingDate, PageText.index:327, M5Tests. It depends on `DailyNotes` (Store).
- `BK/Markdown/SlashCommands.swift`: `SlashCommand` (title/symbol/hint/aliases, `matches(_:includeImage:)`), `EditCommands.slashTrigger` and `EditCommands.slash(...)`, and `CollectionEmbed.markdown(collection:view:)`, which writes the ```` ```bit-view ```` block (callers: BitTextView+Mac:327, iOS/Mac completion, ShareService:100).

**Render/**
- `BK/Render/MathConvert.swift`: `MathConvert.typst(_ latex:) -> String`, a small LaTeX-to-Typst-math parser. Callers: TypstRenderer, ShareService.mathSVG (share SVG), PDFRendering:67 (on-screen masks), ParserTests.
- `BK/Render/TypstRenderer.swift`: the print-settings model (`PrintTemplate`, `PrintFont`, `PrintChoice(stored:kind:)` with legacy names) and `TypstRenderer` (`Options{template, bodyFont: BodyFont, date, imagePath}`, `templateSource`, `render(_:options:)`, a dead `render(_:font:)`, internal `speechParts`, `footnotes`, `body`, `table`, `inline`, `wrap`, `plain`, `escape`, `quoted`, `formatDate`). Callers: Apps/Shared/PDFRendering:95, Mac/iOS PDFExport. HTMLRenderer reaches into `TypstRenderer.footnotes`. **No tests.**
- `BK/Render/HTMLRenderer.swift`: share pages. `HTMLRenderer.render(_:options:) -> (html, blobs)`, `Options{serif, lang, properties, math, image, collection, footer, pageURL, ogImage, url}`, a `Context` that walks blocks and inlines, `collectionHTML`, `propHTML`, `calloutLabel`, `esc`, and inline `css`. Callers: Apps/Shared/ShareService:120, EngineTests:440, HTMLRendererTests. Its output is a stored format: the Worker keeps the HTML.

**Export/**
- `BK/Export/MarkdownExporter.swift`: `MarkdownExporter.files(for:rootId:) -> [File]`, `write(_:to:)`, `zip(_:to:)` (NSFileCoordinator), `fileName(_:)`, front matter (`yamlKey`, `yamlValue`, `yamlString`), `rewriteLinks`, `relative`. The same file holds `CollectionCSV.csv(_:view:)`. Callers: AppServices `Export.zip`, iOS Sheets/CollectionViewController, Mac QuickOpen/EditorViewController (`fileName` is used as a general file-name sanitizer for zip and CSV names).

**Text/**
- `BK/Text/KoreanCheck.swift`: `KoreanCheck.check(_:accepted:) -> [Issue{range, text, replacements, kind}]`, built from word lists and spacing rules. Callers: BitTextKit SpellingMarks (iOS) and `BitTextView+Mac.koreanIssues`, each with its own prose filter. Timed by `KoreanCheckStats` (a bench hook, `-BitShow spelling`).
- `BK/Text/FuzzyMatch.swift`: `FuzzyMatch.score(_:_:) -> Int?`, a subsequence score with 초성 and partial-syllable matching. Callers: AppServices completion (:353), iOS Sheets:89, Mac QuickOpen, SlashCommand.matches.

**Samples/**
- `BK/Samples/SampleDocuments.swift`: `editorSample`, `printEnglish`, `printKorean`, `printSpeech`, `longDocument(words:)`, `wordCount(_:)`, and `SplitMix`. Used by benches (MacBench, IOSBench: `-BitBench`), `-BitExportPDF` (PDFRendering:116), Seed, the iOS EditorViewController:143 fallback (it loads `editorSample` when there is no session), and tests.
- `BK/Samples/Seed.swift`: `Store.seedSamples(includeLongNote:)` (`-BitSeed YES`, via LaunchOptions.seed in AppServices:27), `Store.books`, `seedCollection(title:rows:extra:)` (`-BitSeedCollection N`), and `seedJournal(days:locale:)` (`-BitSeedJournal N`). Related flags in AppServices: `-BitSeedExtra N` makes extra pages; `-BitPage sample|long|today|journal|tasks` uses title aliases tied to these samples (AppServices:62).
- `BK/Samples/DemoContent.swift`: `Store.seedDemo(photos:pdf:) -> Bool` and `Store.DemoFile` (`-BitDemo YES [-BitDemoPhotos dir] [-BitDemoPDF file]`, AppServices:33–46). It writes real, synced notes into the user's own vault and is skipped if "Start here" exists.

**Related, outside the area:** `BK/Store/PageText.swift` (title, plain, wordCount, stats, preview, attachments, firstImage, snippet, searchForms, index) is the "derived from body" layer that all of the above lean on. `BitTextKit/MarkdownStyler.swift` maps `LineStyle` to attributes and re-parses rules and footnotes itself.

## 2. Problems

**Copies between the parser and the renderers (and the styler)**
- `BK/Render/TypstRenderer.swift:419` and `BK/Render/HTMLRenderer.swift:387` [hidden]: both `plain()` fallbacks match inline math with `\$([^$\s][^$]*?)\$` on text the parser already rejected. They disagree with `LineParser.parseInline` (LineParser.swift:287–313: no whitespace before the closing `$`, no digit after it, `\$` escapes). So "Prices like $5 and $10" (in Seed:36 and DemoContent:119) stays text in the editor but becomes math "5 and " in print and on share pages. The comment at Typst:415 ("syntax the editor doesn't parse yet: inline math") is stale.
- `BK/Render/TypstRenderer.swift:374-400` and `BK/Render/HTMLRenderer.swift:333-357` [hidden]: the inline walk is the same algorithm in both (a hidden mask from `contentStart` + markers, then run-by-run). Only `wrap`/`plain` differ. `PageText.plain` (PageText.swift:49) is a third variant that does not hide `contentStart`.
- `BK/Render/TypstRenderer.swift:419` vs `BK/Render/HTMLRenderer.swift:387` [hidden]: the plain-text regex is copied, with drift: HTML accepts `mailto:` in `[text](url)` and print does not. The order of `==mark==`, footnote refs and bare URLs is the same in both and has to be kept in step by hand.
- `BK/Render/TypstRenderer.swift:216-336` vs `BK/Render/HTMLRenderer.swift:147-258` [hidden]: the block walk is copied. Both detect display math by string (`trimmed == "$$"`, `hasPrefix("$$")…`) instead of the parser's `.mathFence/.math/.mathLine`, so they disagree with the parser: a `$$` line indented 4+ spaces is a paragraph to the parser (LineParser.swift:37 requires `indent <= 3`) but math in both renderers. Typst also keeps its own `inCode` flag (Typst:208) that repeats the parser's `.fenced` state.
- `BK/Render/TypstRenderer.swift:322-329` [hidden]: the `.paragraph` branch re-detects image lines with `image()` (Typst:347, `hasPrefix("![") … hasSuffix(")")`), which is looser than `LineParser.imageLine` (no spaces in src, non-empty src, indent ≤ 3). `![x](a b)`, `![x]()` or an indented image prints as an image or placeholder, while HTML (which only handles `.image`) prints it as text. `HTMLRenderer.attachment` (HTML:271) also re-parses the `![alt](src)` string even though the parser's run already holds alt and src.
- `BK/Render/HTMLRenderer.swift:276` vs `BK/Store/PageText.swift:192` [hidden]: two lists of "file, not image" extensions. PageText adds `md` and `json`. Print has no list at all (Typst `image()` gets the file).
- `BK/Render/TypstRenderer.swift:269` and `BK/Render/HTMLRenderer.swift:201` [hidden]: the callout regex `^\[!([A-Za-z]+)\][+-]?\s*` and the "consecutive `>` lines" grouping are copied.
- `BK/Render/HTMLRenderer.swift:482-488` vs `BK/Resources/Print/common.typ:56-60` [hidden]: two tables of callout labels that already differ. `note` is "참고" in HTML and "메모" in print, and HTML has no `success/danger/example/todo` (it falls back to `kind.capitalized`).
- `BK/Render/TypstRenderer.swift:194,318`, `BK/Render/HTMLRenderer.swift:252` and `BitTextKit/MarkdownStyler.swift:254` [hidden]: four regexes for footnote definitions and refs (`^\[\^…\]:`, `\[\^([^\]\s]+)\](:?)`). The editor's definition test is "match at location 0", while the renderers use the raw untrimmed line.
- `BK/Render/TypstRenderer.swift:319`, `BK/Render/HTMLRenderer.swift:253` and `BitTextKit/MarkdownStyler.swift:253` [hidden]: three regexes for a divider rule. The renderers trim spaces only (`trimmingCharacters(in: .whitespaces)` then `^(-{3,}|…)$`), while the styler uses `^\s*…\s*$`. All three only apply on `.paragraph`, by convention.
- `BK/Render/HTMLRenderer.swift:57` [needless]: HTML calls `TypstRenderer.footnotes(doc, units)`, so the share renderer depends on the print renderer's internals.
- `BK/Render/HTMLRenderer.swift:311-319`, `BitTextKit/EditorEngine.swift:352-357` and `BK/Markdown/SlashCommands.swift:206` [hidden]: the ```` ```bit-view collection=p:<id> view=<v> ```` info string is written in one place (`CollectionEmbed.markdown`) and parsed twice with copied `key=value` loops. EditorEngine also needs the closing fence within 3 lines; HTML has no such limit.
- `BK/Render/TypstRenderer.swift:240-250` [hidden]: print has no `bit-view` case, so a collection block prints as an empty ```` ```bit-view ```` raw block. HTML (:153) renders it.
- `BK/Render/TypstRenderer.swift:289,293,297` and `BK/Render/HTMLRenderer.swift:219` [hidden]: the "nesting depth = indent / 2" rule is copied. It must agree with `EditCommands.indent` (EditCommands.swift:136-147, which nests under the parent's content column, 3 under `1. `) and the styler's "a space is half a slot" (MarkdownStyler.swift:490-500).
- `BK/Render/TypstRenderer.swift:342` (`isListLine`), `BK/Render/HTMLRenderer.swift:172` (`isList` closure), `BK/Markdown/EditCommands.swift:50` (`listInfo`) and `BitTextKit/MarkdownStyler.swift:506` [hidden]: four "is this a list line / what is its indent" switches over `BlockKind`. The styler also lists `[.code, .codeFence, .math, .mathFence, .mathLine]` three times (MarkdownStyler.swift:61,150,475).
- `BK/Render/TypstRenderer.swift:465` (`quoted`) and `BK/Export/MarkdownExporter.swift:132` (`yamlString`) [hidden]: the same escaping of backslash and quote.

**Parser vs other parsers**
- `BK/Markdown/PipeTable.swift:59` vs `BK/Markdown/LineParser.swift:215` [hidden]: two definitions of a delimiter row (`cells(...).allSatisfy { contains("-") && "-: " }` vs the `isTableDelimiter` state machine). The `{:` attribute test differs too: PipeTable:68 only needs `hasPrefix("{:")`, while LineParser:64 also needs a trailing `}`. When they disagree, `blocks()` silently drops the table and the rows render as raw text.
- `BK/Markdown/PipeTable.swift:190`, `BK/Export/MarkdownExporter.swift:126` and `BK/Markdown/LineParser.swift:474` [hidden]: the ISO-date shape `\d{4}-\d{2}-\d{2}` is written three ways (two regexes and a hand-written scanner).
- `BK/Markdown/EditCommands.swift:217-224` and `BK/Store/PageText.swift:326-327` [hidden]: `repeatingDate` drops the length that `Recurrence.parse` returned, so `PageText.index` parses the same rule a second time to get it.
- `BK/Markdown/EditCommands.swift:206` (`marker.lowerBound + 3` is the box character) and `BitTextKit/MarkdownStyler.swift:231` (`min(3, …)` is the Mac click target) [hidden]: the shape of the task marker (`- [`) is a convention outside the parser. The "first `.task` marker" lookup is written 5 times (EditCommands:205,240; MarkdownStyler:229,446/518; BitTextView+iOS:793).
- `BitTextKit/BitTextView+iOS.swift:948` (`LineParserAccess.isAlnum`) vs `BK/Markdown/LineParser.swift:488` [hidden]: a copy, needed because `LineParser.isAlnum` is internal. Its semantics differ: `numericType != nil` counts ², ١, ½, while the parser counts only ASCII digits and alphabetic characters.
- `BK/Export/MarkdownExporter.swift:147-150` [needless]: `rewriteLinks` rebuilds the `[[…]]` span by searching nearby markers ("last inline marker before the run, the first 2-wide one after it"). The span is already the open marker's `revealRange`.
- `Apps/Shared/AppServices.swift:407` vs `BK/Store/Store+M5.swift:403` [hidden]: two `[[title|p:id]]` writers. Completion escapes `|`, `[[` and `]]`; `linkMention` does not. Seed and Demo hand-write links.
- `BK/Text/FuzzyMatch.swift:46,53` vs `BK/Store/PageText.swift:224-229` and `BK/Text/KoreanCheck.swift:73` [hidden]: the 초성 table (19 initials), `/588`, and the syllable range `0xAC00…0xD7A3` are each defined in 3–5 places (FuzzyMatch, KoreanCheck, PageText ×3: hasHangul, choseong, Stats).
- `BitTextKit/SpellingMarks.swift:32-43` vs `BitTextKit/BitTextView+Mac.swift:823-852` [hidden]: the "which text is prose for KoreanCheck" filter is copied with drift. iOS skips `.math/.mathLine/.image` lines and link runs. The Mac skips table delimiter and attribute lines, `.bitTable` text and `.mathFence`, but not links. The Mac also has `KoreanIssue` (:839), a mirror of `KoreanCheck.Issue` without `kind`.
- `BK/Render/TypstRenderer.swift:470-478` [hidden]: `formatDate` builds its own `yyyy-MM-dd` DateFormatter instead of using `DailyNotes.date(fromISO:)`.
- `BK/Render/TypstRenderer.swift:44,78` + `Apps/Shared/PDFRendering.swift:51-57` [needless]: three enums for one two-way choice: `PageFont` (app), `PrintFont` (sans/serif, stored) and `TypstRenderer.BodyFont` (sf/ny, passed to Typst). The apps map between them (PDFRendering:57 and :123, Mac PDFExport:39 and :235).
- `BK/Markdown/EditCommands.swift:201` and `BK/Markdown/Recurrence.swift:116` [needless]: the Markdown layer imports Store's `DailyNotes` (today, ISO parse/format). Those are general date helpers that live in Store.

**Samples and launch hooks**
- `BK/Samples/Seed.swift:14` + `BK/Samples/SampleDocuments.swift:8` + `Apps/Mac/MacBench.swift:539` [hidden]: the literal `p:01JD8Y2K` in `editorSample` is rewritten by Seed and searched for by MacBench. `Apps/Mac/MainWindowController.swift:371` and `AppDelegate.swift:124` place the caret after "when they don't.", which is also sample text.
- `Apps/Shared/AppServices.swift:62` [hidden]: the `-BitPage` aliases `"sample": "On writing slowly"` and `"long": "A very long note"` copy the sample titles. `Apps/Mac/MainWindowController.swift:354` (`-BitShow trash`) trashes "Typography" and "Notes on AppKit" by title (Seed:18,29). AppServices:45 and DemoContent:18 both rely on the title "Start here".
- `BK/Samples/Seed.swift:107-112,94-101` vs `BK/Samples/DemoContent.swift:29-48` [hidden]: the book schema (Status/Author/Pages/date/Tags/Owned PropDefs) and the same six books are copied, with different tuple shapes.
- `BK/Samples/SampleDocuments.swift:196` vs `BK/Store/PageText.swift:70` [hidden]: two word counts. Benches report `SampleDocuments.wordCount` (any whitespace token); the app shows `PageText.wordCount`.
- `BK/Samples/SampleDocuments.swift:201` vs `Packages/BitKit/Tests/BitKitTests/ParserTests.swift:103` [surplus]: `SplitMix` and `SeededRandom` are the same code. Tests use `@testable` and could use `SplitMix`.
- `Apps/iOS/EditorViewController.swift:143` [special]: production code loads `SampleDocuments.editorSample` when there is no session. The samples are compiled into shipping BitKit.

**Surplus / dead (grep of Packages and Apps)**
- `BK/Markdown/MarkdownDocument.swift:130` `absoluteRuns(ofLine:)` has no callers.
- `BK/Markdown/PipeTable.swift:215-241` `tableBlock(containingLine:in:)` and `tableBlocksFrom` have no callers (EditorEngine caches `tableBlocks(in:)`).
- `BK/Markdown/EditCommands.swift:234-243` `taskLine(at:document:)` has no callers. Both platforms hit-test the checkbox their own way.
- `BK/Markdown/EditCommands.swift:33-35` `CompletionTrigger.query` has no callers; callers pattern-match instead.
- `BK/Render/TypstRenderer.swift:107-110` `render(_:font:)` ("kept for callers that only pick a font") has no callers.
- `BK/Render/TypstRenderer.swift:40` `PrintTemplate.default(for kind:)` ignores `kind` and has one caller.
- `BK/Render/HTMLRenderer.swift:18` `Options.lang` is never set by any caller. `:491 esc` and `:427 collectionHTML` are `public` but used only inside the file.
- `BK/Render/HTMLRenderer.swift:409` `blobs += nested.blobs`: inline rendering never adds blobs, so this line cannot add anything.
- `BK/Text/KoreanCheck.swift:17,24` `Issue.kind` (`.spelling/.spacing`) is set and never read.
- `BK/Markdown/SlashCommands.swift:97` `includeImage:` is only fed by `Completion.supportsImages` (AppServices.swift:379), a mutable static that is always `true` and never set.
- `BK/Samples/Seed.swift:7` `includeLongNote:` and `:133 locale:` are never passed.

## 3. Special cases

- `BK/Markdown/LineParser.swift:22-31`: the first line is always H1, even if it is a fence or a list. This is deliberate (PLAN §1 Title rule Q14).
- `BK/Markdown/LineParser.swift:289,301`: the inline-math heuristics (no digit after the closing `$`, never `$$`) are deliberate (M3-15, "prices stay text"). The renderers do not follow them (see Problems).
- `BK/Markdown/Recurrence.swift:123` `guardCount < 10_000`: a loop guard in case `Calendar` returns the same date. It is harmless, but `step` could instead return nil.
- `BK/Markdown/Recurrence.swift:33-42`: Korean recurrence words are an extension (M5-1).
- `BK/Markdown/EditCommands.swift:255-257`: in `wrap`, a lone `*` inside `**` does not unwrap. This is needed.
- `BK/Markdown/EditCommands.swift:411`: link completion gives up after 80 units or a `|`. `:422` caps date completion at 17 units with at most one space. `SlashCommands.swift:115` caps slash at 21 units. These are tuned limits and should be kept.
- `BK/Markdown/SlashCommands.swift:198-199`: `.image` and `.collection` return an empty replacement, and the app must know to open a picker (EditorViewController:872, CompletionController:93). This is a call-order convention.
- `BK/Render/TypstRenderer.swift:64-66` `PrintChoice` legacy names (`essay`, `minimal`, `letter-sans`, `daily`): needed for stored synced values (M3-12).
- `BK/Render/TypstRenderer.swift:101` `try? String(contentsOf:)` returns `""` for a missing template, which turns into a confusing Typst compile error. It should be a precondition, since the resources ship with the package.
- `BK/Render/TypstRenderer.swift:253`: the zero-width space inside ```` ``` ```` in raw blocks. This is a needed workaround.
- `BK/Render/TypstRenderer.swift:279`: in the Report template only, `> [!abstract]`/`[!summary]` moves to the top (M3-12, deliberate).
- `BK/Render/TypstRenderer.swift:330`: in the Letter template only, `— Name` becomes a signature (M3-12).
- `BK/Render/TypstRenderer.swift:155`: the English/Korean heading names for speech notecards (M3-12).
- `BK/Render/TypstRenderer.swift:420` and `HTMLRenderer.swift:388`: `try? NSRegularExpression` is compiled on every `plain()` call and falls back to escaping on failure. It cannot fail, and it should be a static (the styler already does this).
- `BK/Render/HTMLRenderer.swift:58`: `lang` overrides the Korean detection, but no caller sets it.
- `BK/Render/HTMLRenderer.swift:276`: the file-extension list (see Problems).
- `BK/Export/MarkdownExporter.swift:75`: `try? removeItem`. It is fine because the destination may not exist.
- `BK/Text/KoreanCheck.swift:96,115,136-142,159-165`: per-word exception tables (`unlessFollowedBy`, `wholeWord`, 몇 일 tails, 않 forms). These are deliberate (M3-1: correct text is never flagged).
- `BK/Samples/*` and `-BitSeed`, `-BitSeedExtra`, `-BitSeedCollection`, `-BitSeedJournal`, `-BitDemo`, `-BitDemoPhotos`, `-BitDemoPDF`, `-BitPage`, `-BitExportPDF`/`-BitTemplate`, `-BitBench`, `-BitShow`/`-BitQuery`/`-BitCaretAfter`: all are read in Apps (AppServices.prepare, LaunchOptions, PDFRendering, MainWindowController), not inside BitKit's general code. That is good. `Apps/iOS/CollectionViewController.swift:56` checks `BitSeedCollection` to decide `benchmarking` in UI code.

## 4. Fix ideas

1. **One block walker for both renderers.** Add `RenderWalk` (or `DocumentBlocks`) in `BK/Render/` that turns a `MarkdownDocument` + units into a flat list of semantic blocks: `title`, `heading(level, inline)`, `paragraph(inline)`, `list(items with depth)`, `task`, `quote(parts)`, `callout(kind, title, parts)`, `code(lang, lines)`, `collectionView(id, view)`, `displayMath(latex)`, `attachments([alt, src])`, `table(PipeTable)`, `rule`, and `footnoteDefs`. Inlines become a span list (`text`, `styled(run)`, `link(url)`, `mark`, `footnoteRef`, `math`). Typst and HTML become two small emitters over it. This removes the copied block and inline walks, the callout, footnote, rule and `$$` regexes, `isListLine`, the `indent/2` rule, the bit-view info parse (via `CollectionEmbed.parse`), and the cross-call into `TypstRenderer.footnotes`. The walker reads the parser's block kinds and payloads (`.mathFence/.mathLine`, the `.image` run payload) instead of re-parsing strings, which fixes the indented-`$$`, loose image and `$5 and $10` divergences. Those three are the only output changes and need sign-off, because share HTML and print would change for those inputs. Typst output should otherwise be byte-identical; check this with a golden test on the four sample documents before and after.
2. **Move the remaining dialect pieces into the parser or one `Dialect` file.** Divider rule, footnote def/ref, callout header, `==highlight==` and `[text](url)` would each be one shared static regex (or parser runs). The styler would use the same predicates instead of its own regexes. To keep typing fast, these can stay lazy, computed only when a line contains `[^`, `==` or `](`, as the styler does today.
3. **Small value helpers on the model:** `BlockKind.listIndent: Int?`, `BlockKind.isMonospaced`, `LineStyle.taskMarker`/`taskBoxOffset`, and `BlockKind.isProse` (or `KoreanCheck.check(line:style:)`, which applies the prose filter once for both platforms and drops the Mac `KoreanIssue` mirror). Make `LineParser.isAlnum` public so `LineParserAccess` can go.
4. **`CollectionEmbed` and `PageLink` as two-way codecs:** `CollectionEmbed.parse(info:) -> (id, view)?` next to `markdown(...)` (used by EditorEngine and HTML). Add `PageLink.markdown(id:title:)` with the escaping that completion already does, used by AppServices, `Store.linkMention`, Seed and Demo. `MarkdownExporter.rewriteLinks` should use the open marker's `revealRange`.
5. **`Hangul` enum in `BK/Text/`:** syllable range, `choseong(of:)`, the compatibility-jamo table and `coda`. KoreanCheck, FuzzyMatch and PageText (search forms, stats) all use it.
6. **Make `Recurrence.parse`'s length visible:** `repeatingDate` returns `(run, rule, length)`, and PageText.index stops parsing twice. Move `DailyNotes.isoDate/date(fromISO:)/today/adding` into a neutral `ISODate` helper (still in BitKit) that Markdown, Render (`formatDate`), PipeTable (`effectiveType`) and the exporter (`yamlValue`) all use.
7. **Fold the print font into one type.** `PrintFont` already stores sans/serif. Give it the `sf`/`ny` raw mapping for Typst (`var typstName`) and delete `TypstRenderer.BodyFont`. `PrintTemplate.file(_:)` then takes a `PrintFont`. The stored `printTemplate` strings stay the same.
8. **Samples:** one `SampleBooks` (schema + rows) for Seed and Demo; named constants for the sample titles and the link id (`SampleDocuments.titles.sample`, `.long`, `SampleDocuments.craftLinkId`) that AppServices `-BitPage`, MacBench and `-BitShow trash` use; delete `SeededRandom` in tests; benches report `PageText.wordCount` (or keep a separate bench count, but name it as such). Consider gating `EditorViewController.swift:143` behind a launch option or `#if DEBUG`.
9. **Delete the dead code listed above**: absoluteRuns, tableBlock(containingLine:), taskLine, CompletionTrigger.query, render(_:font:), Options.lang, Issue.kind, includeImage/supportsImages, `default(for:)`'s parameter, Seed's unused parameters, the nested-blobs line. Narrow `HTMLRenderer.esc` and `collectionHTML` to internal.

## 5. Comments

About 25–30 comments in the area restate the code (out of roughly 250). Most comments here explain the dialect, Korean rules or deliberate choices and should be kept. Representative ones that only restate the code:
- `BK/Export/MarkdownExporter.swift:26` `// Assign paths.`
- `BK/Markdown/EditCommands.swift:84` `// End the list: the line becomes empty.`
- `BK/Markdown/LineParser.swift:94` ``// Task: `- [ ] ` / `- [x] ` ``
- `BK/Render/TypstRenderer.swift:39` `/// The default for a page: Simple.`
- `BK/Render/HTMLRenderer.swift:490` `/// Escapes text for HTML content and attribute values.`

Stale comments (worse than restating):
- `BK/Markdown/EditCommands.swift:197`: "Flips … (absolute offset of the box character)". The parameter is a line index, and the next line repeats the doc.
- `BK/Render/TypstRenderer.swift:107`: "Kept for callers…" (there are no callers).
- `BK/Render/TypstRenderer.swift:415`: "the editor doesn't parse yet: inline math" (it has parsed inline math since M3).
- `PLAN.md §3` row "KaTeX on share pages" vs `HTMLRenderer` using Typst SVG (M4-11).

## 6. Tests

**ParserTests.swift**
- `blocksAndTitleRule`: keep. It covers the block kinds, the title rule, code not parsed inline, and `#tag` not being a heading.
- `inlineRunsAndMarkers`: keep. Runs, payloads, marker kinds and reveal edges are the contract the styler relies on. (`lines[1 - 1]` is a confusing way to write 0.)
- `emphasisEdgeCases`: keep. These are CommonMark edge cases plus a Korean particle.
- `incrementalMatchesFullParse`: keep. This fuzz test is the most valuable one, the invariant for `applyEdit`. If fix idea 8 lands, replace `SeededRandom` with `SplitMix`.
- `slashCommandsEditTheLine`: keep. It checks the edits as text, plus the cases where `/` must not open slash commands.
- `pipeTableRoundTrip`: keep. It covers round-tripping, the one-line cell edit, sort order and an incremental edit. It should gain a case where the two delimiter definitions must agree.
- `mathParsesAndConvertsToTypst`: keep. The exact Typst strings are behavior (print source), not internals. It should gain a renderer-level case for `$5 and $10`, which would currently fail through `plain()`.

**HTMLRendererTests.swift**
- `samplePagesHaveThePrintStructure`: keep. Share HTML is a stored format, so the exact-string asserts protect "share HTML unchanged" during the refactor.
- `koreanPageAndCollections`: keep. It covers the Korean callout label, `lang`, the math fallback, and the collection embed with escaping and sort.

**KoreanTests.swift**
- `checkFlagsMistakesAndLeavesCorrectTextAlone`: keep. It pins both the positive and the negative lists, plus UTF-16 ranges and `accepted`.
- `searchIgnoresSpacingAndMatchesChoseongInBodies`: keep. It really tests Store/PageText search (the shadow table) and could move to StoreTests, but it is behavior, not implementation.

**Coverage gaps** (no test anywhere in BitKitTests or Apps): TypstRenderer (a golden test on the sample documents is needed before fix idea 1), MarkdownExporter (front matter, link rewriting, paths), `EditCommands.newline/indent/deleteBackward/wrap/makeTask/cycleHeading/snapCaret/tapCaret`, FuzzyMatch, PrintChoice legacy parsing, CollectionCSV.
