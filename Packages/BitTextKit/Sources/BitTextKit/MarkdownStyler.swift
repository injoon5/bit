import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Maps parse results to text attributes.
///
/// Rules (live preview):
/// - The storage is always the exact markdown. Markers are hidden with
///   attributes only, so caret, undo and IME offsets map 1:1.
/// - Inline markers (`**`, `` ` ``, `[[`, `]]`, `@`) collapse to zero width
///   (a 0.01 pt clear font) when hidden and show dimmed when the caret touches their span.
/// - Block markers (`- `, `- [ ] `, `> `) keep their width in both states and
///   only change color, so nothing reflows when the caret arrives. Bullets,
///   checkboxes and the quote bar are drawn by `BitLayoutFragment` in the
///   marker's place.
/// - Heading markers (`## `) on the Mac collapse like inline markers and, when
///   revealed, are drawn by `BitLayoutFragment` hanging in the margin left of
///   the column. The text container is exactly the column, so selections line
///   up with the text. On iPhone they show inline.
final class MarkdownStyler {

    var theme: EditorTheme { didSet { if theme != oldValue { widths.removeAll(); words.removeAll(); taskFonts.removeAll() } } }

    /// iPhone: bit's own Korean spelling marks (the Mac adds them to the system checker instead).
    var spelling: SpellingMarks?
    /// Extra space after the title for the properties grid.
    var titleGap: CGFloat = 0

    init(theme: EditorTheme) {
        self.theme = theme
    }

    // MARK: - Line context

    /// Everything about a line's look that does not depend on its runs.
    struct LineContext {
        var size: CGFloat
        var weight: PlatformFontWeight
        var mono: Bool
        var font: PlatformFont
        var baselineOffset: CGFloat
        var base: [NSAttributedString.Key: Any]
    }

    /// Text widths by font and string (`width(_:font:)`).
    private var widths: [String: CGFloat] = [:]

    /// The one `LineDrawing` for a size and offset.
    private var lineDrawings: [SIMD2<Double>: LineDrawing] = [:]
    private func lineDrawing(size: CGFloat, baselineOffset: CGFloat) -> LineDrawing {
        let key = SIMD2(Double(size), Double(baselineOffset))
        if let known = lineDrawings[key] { return known }
        let made = LineDrawing(size: size, baselineOffset: baselineOffset)
        lineDrawings[key] = made
        return made
    }

    func context(for style: LineStyle) -> LineContext {
        let block = style.block
        let isTitle = style.isTitle
        // A caption under an image: small and secondary.
        let size = style.isCaption ? EditorMetrics.captionSize(bodySize: theme.bodySize) : theme.size(for: block, isTitle: isTitle)
        let weight = theme.weight(for: block, isTitle: isTitle)
        let mono: Bool = {
            switch block { case .code, .codeFence, .math, .mathFence, .mathLine: return true; default: return false }
        }()
        let font = BitFonts.font(theme.font, size: size, weight: weight, mono: mono)
        let lineHeight = style.isCaption ? EditorMetrics.captionLineHeight(bodySize: theme.bodySize) : theme.lineHeight(for: block, isTitle: isTitle)
        // TextKit puts the extra space of a fixed line height above the glyphs;
        // move the baseline up by half of it so text sits centered in its line.
        let natural = font.ascender - font.descender
        let baselineOffset = max(0, (lineHeight - natural) / 2).rounded(.toNearestOrEven)

        var base: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PlatformColor.bitText,
            .baselineOffset: baselineOffset,
            .bitLine: lineDrawing(size: size, baselineOffset: baselineOffset),
        ]
        if isTitle { base[.kern] = -0.022 * size }
        else if case .heading = block { base[.kern] = -0.012 * size }
        // The smallest heading is also the quietest.
        if case .heading(let level) = block, level >= 6, !isTitle { base[.foregroundColor] = PlatformColor.bitSecondary }
        if case .codeFence = block { base[.foregroundColor] = PlatformColor.bitTertiary }
        if case .mathFence = block { base[.foregroundColor] = PlatformColor.bitTertiary }
        if case .task(_, true) = block { base[.foregroundColor] = PlatformColor.bitSecondary }
        if style.isCaption { base[.foregroundColor] = PlatformColor.bitSecondary }
        return LineContext(size: size, weight: weight, mono: mono, font: font,
                           baselineOffset: baselineOffset, base: base)
    }

    // MARK: - Applying styles

    /// How a line of a block that doesn't show as text is styled: its text is
    /// hidden, and the block's first line reserves the block's height.
    enum BlockLineMode {
        /// The first line of a table or a `bit-view` embed: a view
        /// lies over the `height` it reserves. `id`: the block's number (`.bitBlockID`).
        case overlay(height: CGFloat, id: Int)
        /// Every other line of a table or an embed: collapsed to nothing.
        case overlayRest
        /// The first line of display math while the caret is outside it:
        /// the fragment draws the formula in the `height` it reserves.
        case math(MathDrawing, height: CGFloat)
        /// The first line of an attachment run (images, a gallery, file chips)
        /// while the caret is outside it: the fragment draws them.
        case attachments(AttachmentDrawing, height: CGFloat)
        /// Every other line of display math or an attachment run.
        case collapsed
    }

    /// Restyles one line of `storage`. `selection` decides which markers are revealed.
    /// `captionTail`: on a caption line, how far the image above it ends short of the column's right edge (it centers under the image).
    /// `below`: an attachment run this line (the last of its source lines) keeps drawn under itself.
    /// `quoteBefore`, `quoteAfter`: the quote depth of the line before and after (0: not a quote), so a quote's bars join theirs.
    /// `opened`: the link or date whose source was opened on purpose (Edit Link), in document offsets.
    func apply(line: MarkdownDocument.Line, to storage: NSTextStorage, selection: Range<Int>?, opened: Range<Int>? = nil,
               mode: BlockLineMode? = nil, captionTail: CGFloat = 0,
               below: AttachmentDrawing? = nil, quoteBefore: Int = 0, quoteAfter: Int = 0) {
        // Styling sets whole attribute sets; what the system keeps on the text goes back after.
        let kept = Self.systemAttributes(in: storage, range: NSRange(location: line.start, length: line.fullEnd - line.start))
        style(line: line, storage: storage, selection: selection, opened: opened, mode: mode, captionTail: captionTail,
              below: below, quoteBefore: quoteBefore, quoteAfter: quoteAfter)
        for (key, value, range) in kept { storage.addAttribute(key, value: value, range: range) }
    }

    /// Attributes the system owns and a restyle must keep: dictation alternatives (tap a dictated
    /// word for others), the marks that let an autocorrection be reverted, spelling state.
    static let systemKeys: Set<NSAttributedString.Key> = [
        NSAttributedString.Key("NSTextAlternatives"), NSAttributedString.Key("NSTextAlternativesDisplayStyle"),
        NSAttributedString.Key("NSTextCorrection"), NSAttributedString.Key("NSTemporaryTextCorrection"),
        NSAttributedString.Key("NSSpellingState"),
    ]

    static func systemAttributes(in storage: NSTextStorage, range: NSRange) -> [(NSAttributedString.Key, Any, NSRange)] {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return [] }
        var kept: [(NSAttributedString.Key, Any, NSRange)] = []
        storage.enumerateAttributes(in: range, options: []) { attributes, r, _ in
            for (key, value) in attributes where systemKeys.contains(key) { kept.append((key, value, r)) }
        }
        return kept
    }

    private func style(line: MarkdownDocument.Line, storage: NSTextStorage, selection: Range<Int>?, opened: Range<Int>?,
                       mode: BlockLineMode?, captionTail: CGFloat,
                       below: AttachmentDrawing?, quoteBefore: Int, quoteAfter: Int) {
        let style = line.style
        let ctx = context(for: style)
        let full = NSRange(location: line.start, length: line.fullEnd - line.start)
        guard full.length > 0 else { return }
        if let mode {
            let p = NSMutableParagraphStyle()
            var a: [NSAttributedString.Key: Any] = [.font: BitFonts.hidden, .foregroundColor: PlatformColor.clear]
            let height: CGFloat
            switch mode {
            case .overlay(let h, let id):
                height = h
                a[.bitTable] = "t"
                a[.bitBlockID] = id
            case .overlayRest:
                height = 0.01
                a[.bitTable] = "c"
            case .math(let drawing, let h):
                height = h
                a[.bitMathBlock] = drawing
            case .attachments(let drawing, let h):
                height = h
                a[.bitAttachments] = drawing
            case .collapsed:
                height = 0.01
            }
            p.minimumLineHeight = height
            p.maximumLineHeight = height
            a[.paragraphStyle] = p
            storage.setAttributes(a, range: full)
            return
        }

        var base = ctx.base
        let edge = Self.blockEdge(of: line)
        let (paragraph, slotKern) = paragraphStyle(for: style, ctx: ctx, line: line, storage: storage, captionTail: captionTail, edge: edge)
        base[.paragraphStyle] = paragraph
        switch style.block {
        case .code, .codeFence, .math, .mathFence, .mathLine:
            base[.bitBlock] = BlockDecoration.code.rawValue
            base[.bitBlockEdge] = edge.rawValue
        case .quote:
            base[.bitQuote] = QuoteDrawing(depth: max(1, style.quoteDepth), before: quoteBefore, after: quoteAfter,
                                           slot: EditorMetrics.quoteSlot(size: ctx.size))
        default: break
        }
        storage.setAttributes(base, range: full)
        let lineSelection = selection.map { ($0.lowerBound - line.start)..<($0.upperBound - line.start) }
        let lineOpened = opened.map { ($0.lowerBound - line.start)..<($0.upperBound - line.start) }
        // A fence (``` or ~~~) is its block's padding: its marks collapse and its language stays as a
        // small label, until the caret is on the line.
        if case .codeFence = style.block, line.length > 0,
           !(lineSelection.map { $0.lowerBound <= line.length && $0.upperBound >= 0 } ?? false) {
            let units = (storage.string as NSString).utf16Units(in: line.start..<line.end)
            var n = 0
            while n < units.count, n < 3, units[n] == 0x20 { n += 1 }
            if n < units.count {
                let mark = units[n]
                while n < units.count, units[n] == mark { n += 1 }
                storage.addAttributes([.font: BitFonts.hidden, .foregroundColor: PlatformColor.clear], range: NSRange(location: line.start, length: n))
            }
        }

        // Checked tasks: strike through the words, up to the last one before a date
        // (not the space before the date chip, not the chip).
        if case .task(_, true) = style.block, style.contentStart < line.length {
            var end = line.length
            if let date = style.runs.first(where: { $0.style.contains(.date) }) {
                end = style.markers.first(where: { $0.range.upperBound == date.range.lowerBound })?.range.lowerBound ?? date.range.lowerBound
            }
            let text = (storage.string as NSString).substring(with: NSRange(location: line.start, length: end))
            end = (text as NSString).length - (text.reversed().prefix { $0 == " " || $0 == "\t" }.count)
            if end > style.contentStart {
                storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                       .strikethroughColor: PlatformColor.bitTertiary],
                                      range: NSRange(location: line.start + style.contentStart, length: end - style.contentStart))
            }
        }
        // Image lines with the caret in them, and table syntax that isn't a
        // table (yet): the source recedes, pipes and the delimiter row too.
        switch style.block {
        case .image:
            storage.addAttribute(.foregroundColor, value: PlatformColor.bitTertiary, range: full)
        case .tableDelimiter, .tableAttributes:
            storage.addAttribute(.foregroundColor, value: PlatformColor.bitTertiary, range: full)
        case .tableRow:
            let text = (storage.string as NSString).substring(with: NSRange(location: line.start, length: line.length))
            var offset = 0
            for unit in text.utf16 {
                if unit == 0x7C { storage.addAttribute(.foregroundColor, value: PlatformColor.bitTertiary, range: NSRange(location: line.start + offset, length: 1)) }
                offset += 1
            }
        default: break
        }
        if case .ordered = style.block {
            storage.addAttribute(.foregroundColor, value: PlatformColor.bitSecondary,
                                 range: NSRange(location: line.start, length: style.contentStart))
        }

        // Chips (inline code, dates) keep room on each side of their text, inside their fill. The
        // room is a kern on the hidden markers at their ends, set with the marker itself, so it
        // costs no write of its own. A date reads in words: see `dateChipAttributes`.
        // (A line without runs has no chip and no highlight: most lines of a long page.)
        let chips = style.runs.isEmpty ? ChipPlan() : chipPlan(style, lineSelection: lineSelection, opened: lineOpened)
        for run in style.runs {
            let range = NSRange(location: line.start + run.range.lowerBound, length: run.range.count)
            var attributes = attributes(for: run.style, payload: run.payload, ctx: ctx, base: base)
            if run.style.contains(.highlight) {
                attributes[.bitHighlight] = HighlightDrawing(bleed: chips.shownHighlights.contains { $0.overlaps(run.range) } ? 0 : EditorMetrics.highlightBleed)
            }
            if chips.dates.contains(run.range.lowerBound), let iso = run.payload {
                // The first character reserves the chip's width; the rest are collapsed behind it.
                let (first, rest) = dateChipAttributes(iso, block: style.block, ctx: ctx, from: attributes)
                storage.setAttributes(first, range: NSRange(location: range.location, length: 1))
                storage.setAttributes(rest, range: NSRange(location: range.location + 1, length: range.length - 1))
            } else if let kind = chips.sources[run.range.lowerBound] {
                var attributes = attributes
                attributes[.bitChip] = kind.rawValue
                storage.setAttributes(attributes, range: range)
            } else {
                storage.setAttributes(attributes, range: range)
            }
        }

        // A task's marker is set small, so `- [ ] ` fits the slot every list mark shares, shown or not.
        let emptyTask = style.contentStart >= line.length
        for marker in style.markers {
            let range = NSRange(location: line.start + marker.range.lowerBound, length: marker.range.count)
            let revealed = lineSelection.map { marker.isRevealed(by: $0, opened: lineOpened) } ?? false
            var attributes = markerAttributes(marker, revealed: revealed, style: style, ctx: ctx,
                                              base: base, storage: storage, absolute: range)
            if let room = chips.padded[marker.range.lowerBound], marker.range.count > 0 {
                attributes[.kern] = room / CGFloat(marker.range.count)
            }
            if !revealed, marker.kind == .inline, let within = chips.highlights.first(where: { $0.lowerBound < marker.range.lowerBound && marker.range.upperBound < $0.upperBound }) {
                // A hidden marker inside a highlight (the `**` of bold text in it): the stroke runs on through it.
                attributes[.bitHighlight] = HighlightDrawing(bleed: chips.shownHighlights.contains(within) ? 0 : EditorMetrics.highlightBleed)
            }
            if let kind = chips.sourceMarkers[marker.range.lowerBound] {
                // The caret is on the chip: its marker shows, inside the chip.
                attributes[.bitChip] = kind.rawValue
                if kind == .dateSource { attributes[.font] = dateFont(ctx) }
            }
            if isTask(marker.kind) {
                let body = attributes[.font]
                attributes[.font] = taskMarkerFont(ctx)
                storage.setAttributes(attributes, range: range)
                // A task line with nothing after its marker keeps one character in the line's own
                // font, so its baseline is where it will be once there is text.
                if emptyTask, let body, range.length > 1 {
                    storage.addAttribute(.font, value: body, range: NSRange(location: NSMaxRange(range) - 1, length: 1))
                }
            } else {
                storage.setAttributes(attributes, range: range)
            }
        }
        // A web link ends in a small diagonal arrow. The `]` that closes its text (hidden, and never
        // broken from the text before it) reserves the room, a kern, so the arrow can't wrap away
        // from the link; it carries the link too, so a click on the arrow is a click on the link.
        // The text's underline stops where the text does. Not while the caret is on the link: then
        // its source shows.
        let hasWebLink = style.runs.contains { $0.style.contains(.url) }
        for marker in style.markers where hasWebLink && marker.kind == .inline && marker.range.lowerBound > 0 && !marker.range.isEmpty
            && !(lineSelection.map { marker.isRevealed(by: $0, opened: lineOpened) } ?? false) {
            guard let url = style.runs.first(where: { $0.style.contains(.url) && $0.range.upperBound == marker.range.lowerBound })?.payload else { continue }
            let heavy = ctx.weight.rawValue >= PlatformFontWeight.semibold.rawValue
            let pointSize = EditorMetrics.linkArrowSize(size: ctx.size)
            let width = SymbolImages.size("arrow.up.right", pointSize: pointSize, bold: heavy).width
            var extra: [NSAttributedString.Key: Any] = [
                .bitLinkArrow: SymbolDrawing(name: "arrow.up.right", pointSize: pointSize, bold: heavy, width: width, textSize: ctx.size),
                .kern: EditorMetrics.linkArrowGap(size: ctx.size) + width + EditorMetrics.linkArrowTail,
                .bitURL: url,
                .baselineOffset: ctx.baselineOffset,
            ]
            #if os(macOS)
            if let link = URL(string: url) { extra[.link] = link }
            #endif
            storage.addAttributes(extra, range: NSRange(location: line.start + marker.range.lowerBound, length: 1))
        }
        // Inline math: with the caret away, the source collapses and its
        // first character's kern reserves the formula's width; the fragment
        // draws the formula there. With the caret on it, the source shows.
        for run in style.runs where run.style.contains(.math) {
            guard let latex = run.payload, !run.range.isEmpty else { continue }
            let spanRevealed = lineSelection.map { sel in
                style.markers.contains { $0.revealRange.map { $0.contains(run.range.lowerBound) } == true && $0.isRevealed(by: sel, opened: lineOpened) }
            } ?? false
            let r = NSRange(location: line.start + run.range.lowerBound, length: run.range.count)
            if spanRevealed {
                storage.addAttribute(.foregroundColor, value: PlatformColor.bitText, range: r)
                continue
            }
            let size = ctx.size
            storage.addAttributes([.font: BitFonts.hidden, .foregroundColor: PlatformColor.clear,
                                   .bitMath: MathDrawing(latex: latex, size: size)], range: r)
            storage.removeAttribute(.bitChip, range: r)
            // The width goes on the first character: a wrap inside the hidden source
            // (LaTeX has spaces) then only carries zero-width characters along.
            storage.addAttribute(.kern, value: MathImages.inlineWidth(latex, size: size), range: NSRange(location: r.location, length: 1))
        }
        styleRuleAndFootnotes(line: line, style: style, ctx: ctx, storage: storage, lineSelection: lineSelection)
        #if os(macOS)
        if let m = style.markers.first(where: { if case .task = $0.kind { return true }; return false }) {
            storage.addAttribute(.link, value: EditorLinkURL.task,
                                 range: NSRange(location: line.start + m.range.lowerBound, length: min(EditorMetrics.taskClickCharacters, m.range.count)))
        }
        #endif
        if let spelling, line.length > 0,
           let issues = spelling.issues(forLine: (storage.string as NSString).substring(with: NSRange(location: line.start, length: line.length))) {
            for issue in issues {
                storage.addAttribute(.bitSpelling, value: true,
                                     range: NSRange(location: line.start + issue.range.lowerBound, length: issue.range.count))
            }
        }
        if let (location, kern) = slotKern {
            storage.addAttribute(.kern, value: kern, range: NSRange(location: location, length: 1))
        }
        if let (range, kern) = indentKern(for: style, ctx: ctx, line: line, storage: storage) {
            storage.addAttribute(.kern, value: kern, range: range)
        }
        if let below { storage.addAttribute(.bitAttachmentsBelow, value: below, range: full) }
        // A chip that shows its source keeps its room outside its markers: after its last
        // character, and on the character before its first (added to any kern that one has).
        for index in chips.roomAfter where index >= 0 && index < line.length {
            let at = line.start + index
            let kern = storage.attribute(.kern, at: at, effectiveRange: nil) as? CGFloat ?? 0
            storage.addAttribute(.kern, value: kern + EditorMetrics.chipPad, range: NSRange(location: at, length: 1))
        }
    }

    // MARK: - Dividers and footnotes (your note: they only showed in print)

    /// `---` on its own line is drawn as a hairline (the text shows at the
    /// caret, like other markers). `[^1]` is a small raised number in the
    /// accent color; a `[^1]: …` definition line is set smaller and quieter.
    private func styleRuleAndFootnotes(line: MarkdownDocument.Line, style: LineStyle, ctx: LineContext,
                                       storage: NSTextStorage, lineSelection: Range<Int>?) {
        guard line.length > 0 else { return }
        if case .code = style.block { return }
        if case .codeFence = style.block { return }
        let text = (storage.string as NSString).substring(with: NSRange(location: line.start, length: line.length))
        let ns = text as NSString
        func touched(_ r: NSRange) -> Bool {
            guard let sel = lineSelection else { return false }
            return sel.lowerBound <= NSMaxRange(r) && sel.upperBound >= r.location
        }
        let lineRange = NSRange(location: line.start, length: line.length)
        if case .paragraph = style.block, Dialect.isRule(text) {
            if touched(NSRange(location: 0, length: ns.length)) {
                storage.addAttribute(.foregroundColor, value: PlatformColor.bitTertiary, range: lineRange)
            } else {
                storage.addAttributes([.foregroundColor: PlatformColor.clear, .bitBlock: BlockDecoration.rule.rawValue], range: lineRange)
            }
            return
        }
        guard text.contains("[^") else { return }
        let small = BitFonts.font(theme.font, size: (ctx.size * 0.72).rounded(), weight: .semibold)
        for (whole, id, isDefinition) in Dialect.footnoteRanges(in: text) {
            if isDefinition {
                let rest = NSRange(location: line.start + NSMaxRange(whole), length: ns.length - NSMaxRange(whole))
                if rest.length > 0 {
                    storage.addAttributes([.foregroundColor: PlatformColor.bitSecondary,
                                           .font: BitFonts.font(theme.font, size: (ctx.size * 0.88).rounded())], range: rest)
                }
            }
            let abs = NSRange(location: line.start + whole.location, length: whole.length)
            if touched(whole) {
                storage.addAttribute(.foregroundColor, value: PlatformColor.bitTertiary, range: abs)
                continue
            }
            // `[^` and `]` (and `:`) collapse; the id is a raised number.
            let open = NSRange(location: line.start + whole.location, length: id.location - whole.location)
            let close = NSRange(location: line.start + NSMaxRange(id), length: NSMaxRange(whole) - NSMaxRange(id))
            for r in [open, close] where r.length > 0 {
                storage.addAttributes([.font: BitFonts.hidden, .foregroundColor: PlatformColor.clear], range: r)
            }
            if isDefinition {
                // The note's own number stands on the line, at the note's size (raised, as a
                // reference is, it floated a third of a line above the text it starts).
                storage.addAttributes([.font: BitFonts.font(theme.font, size: (ctx.size * 0.88).rounded(), weight: .semibold),
                                       .foregroundColor: PlatformColor.bitAccent],
                                      range: NSRange(location: line.start + id.location, length: id.length))
            } else {
                storage.addAttributes([.font: small, .foregroundColor: PlatformColor.bitAccent,
                                       .baselineOffset: (ctx.baselineOffset + ctx.size * 0.32).rounded()],
                                      range: NSRange(location: line.start + id.location, length: id.length))
            }
            if isDefinition, NSMaxRange(whole) < ns.length {
                storage.addAttribute(.kern, value: (ctx.size * 0.4).rounded(), range: NSRange(location: line.start + NSMaxRange(id), length: 1))
            }
        }
    }

    func attributes(for style: InlineStyle, payload: String?, ctx: LineContext,
                    base: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var a = base
        var weight = ctx.weight
        var size = ctx.size
        var mono = ctx.mono
        var family = theme.font
        if style.contains(.strong), weight.rawValue < PlatformFontWeight.semibold.rawValue { weight = .semibold }
        if style.contains(.link), weight.rawValue < PlatformFontWeight.medium.rawValue { weight = .medium }
        if style.contains(.code) || style.contains(.math) {
            mono = true
            size = (ctx.size * 0.88).rounded()
            a[.bitChip] = ChipKind.code.rawValue
        }
        if style.contains(.date) {
            if let payload {
                a[.bitDate] = payload
                #if os(macOS)
                a[.link] = EditorLinkURL.date(payload)
                #endif
            }
            family = .sfPro
            size = (ctx.size * 0.84).rounded()
            weight = .semibold
            a[.foregroundColor] = PlatformColor.bitAccent
            a[.bitChip] = ChipKind.date.rawValue
        }
        if style.contains(.strike) {
            a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            a[.strikethroughColor] = PlatformColor.bitSecondary
            a[.foregroundColor] = PlatformColor.bitSecondary
        }
        if style.contains(.url), let payload {
            // A link out of bit: the accent, over a fine underline of its own color (page links
            // stay the text's color: they go nowhere).
            a[.foregroundColor] = PlatformColor.bitAccent
            a[.underlineStyle] = NSUnderlineStyle.single.rawValue
            a[.underlineColor] = PlatformColor.bitAccent.withAlphaComponent(0.32)
            a[.bitURL] = payload
            #if os(macOS)
            if let url = URL(string: payload) { a[.link] = url }
            #endif
        }
        if style.contains(.tag) {
            a[.foregroundColor] = PlatformColor.bitAccent
            #if os(macOS)
            // A click opens the tag's search.
            if let payload { a[.link] = EditorLinkURL.tag(payload) }
            #endif
        }
        if style.contains(.link) {
            a[.underlineStyle] = NSUnderlineStyle.single.rawValue
            a[.underlineColor] = PlatformColor.bitTertiary
            if let payload {
                a[.bitLink] = payload
                #if os(macOS)
                // A heading link links its page; the heading is read from `.bitLink` on click.
                if let id = PageLink.target(payload)?.id { a[.link] = EditorLinkURL.page(Substring(id)) }
                #endif
            }
        }
        a[.font] = BitFonts.font(family, size: size, weight: weight, italic: style.contains(.emphasis), mono: mono)
        return a
    }

    private func markerAttributes(_ marker: HiddenMarker, revealed: Bool, style: LineStyle, ctx: LineContext,
                                  base: [NSAttributedString.Key: Any], storage: NSTextStorage,
                                  absolute: NSRange) -> [NSAttributedString.Key: Any] {
        let collapsed: [NSAttributedString.Key: Any] = [
            .font: BitFonts.hidden,
            .foregroundColor: PlatformColor.clear,
            .paragraphStyle: base[.paragraphStyle] as Any,
            .bitLine: base[.bitLine] as Any,
        ]
        switch marker.kind {
        case .linkTarget:
            return collapsed

        case .inline:
            if !revealed { return collapsed }
            var a = storage.attributes(at: absolute.location, effectiveRange: nil)
            a[.foregroundColor] = PlatformColor.bitTertiary
            a[.underlineStyle] = nil
            a[.bitChip] = nil
            a[.link] = nil
            a[.bitLink] = nil
            a[.bitDate] = nil
            a[.bitURL] = nil
            a[.strikethroughStyle] = nil
            return a

        case .heading:
            // No margin to hang them in (iPhone): a heading's hashes never show, the title's
            // included. They would push the line sideways under the caret.
            if !theme.hangsHeadingMarkers { return collapsed }
            var a = collapsed
            if revealed {
                let text = (storage.string as NSString).substring(with: absolute).trimmingCharacters(in: .whitespaces)
                a[.bitHangingMarker] = NSAttributedString(string: text, attributes: [
                    .font: BitFonts.font(theme.font, size: ctx.size, weight: .medium),
                    .foregroundColor: PlatformColor.bitTertiary,
                ])
            }
            return a

        case .bullet, .task, .quote:
            var a = base
            a[.strikethroughStyle] = nil
            a[.foregroundColor] = revealed ? PlatformColor.bitTertiary : PlatformColor.clear
            // A revealed `>` stands in for the quote's bars; drawing both put a
            // bar right under the caret. (The fragment reads .bitQuote at the
            // line's first character, which is this marker.)
            if revealed, case .quote = marker.kind, var quote = a[.bitQuote] as? QuoteDrawing {
                quote.showsBars = false
                a[.bitQuote] = quote
            }
            if !revealed {
                switch marker.kind {
                case .bullet: a[.bitDecoration] = MarkDrawing(kind: .bullet, size: ctx.size)
                case .task(let checked): a[.bitDecoration] = MarkDrawing(kind: checked ? .taskDone : .task, size: ctx.size)
                default: break
                }
            }
            return a   // the slot kern is added at the end of apply(line:)
        }
    }

    // MARK: - Paragraph styles

    /// The paragraph style for a line, plus the kern (at an absolute location)
    /// that pads its block marker to a fixed slot.
    private func paragraphStyle(for style: LineStyle, ctx: LineContext, line: MarkdownDocument.Line,
                                storage: NSTextStorage, captionTail: CGFloat = 0, edge: BlockEdge = []) -> (NSParagraphStyle, (Int, CGFloat)?) {
        let p = NSMutableParagraphStyle()
        var slotKern: (Int, CGFloat)? = nil
        // The text container is the column itself; nothing is indented into a margin.
        let lh = theme.lineHeight(for: style.block, isTitle: style.isTitle)
        p.minimumLineHeight = lh
        p.maximumLineHeight = lh
        p.paragraphSpacing = (theme.bodySize * 0.25).rounded()
        p.lineBreakStrategy = .standard

        switch style.block {
        case .heading(let level):
            if style.isTitle {
                // The properties grid sits in the space after the title.
                p.paragraphSpacing = EditorMetrics.titleSpacing(bodySize: theme.bodySize) + titleGap
            } else {
                p.paragraphSpacingBefore = (theme.bodySize * (level <= 1 ? 1.1 : level == 2 ? 0.9 : 0.6)).rounded()
                p.paragraphSpacing = (theme.bodySize * 0.3).rounded()
            }

        case .bullet, .task, .quote:
            guard let marker = style.markers.first(where: { [.bullet, .quote].contains($0.kind) || isTask($0.kind) }) else { break }
            let indentText = substring(storage, line, 0..<marker.range.lowerBound)
            let indentWidth = visualIndent(indentText, ctx: ctx)
            let markerText = substring(storage, line, marker.range)
            // Bullets, numbers and tasks share one slot (`EditorMetrics.listIndent`), so a mixed
            // list has one text edge. A marker wider than the slot (an odd font) widens its own line.
            let natural: CGFloat
            let slot: CGFloat
            switch marker.kind {
            case .bullet:
                natural = width(markerText, font: ctx.font)
                slot = max(natural, EditorMetrics.listIndent(size: ctx.size))
            case .quote:
                natural = width(markerText, font: ctx.font)
                slot = max(natural, EditorMetrics.quoteSlot(size: ctx.size) * CGFloat(max(1, style.quoteDepth)))
            default:
                // The marker is set small (its last character in the line's own font when nothing follows it: see `apply`).
                natural = style.contentStart >= line.length
                    ? width(String(markerText.dropLast()), font: taskMarkerFont(ctx)) + width(String(markerText.suffix(1)), font: ctx.font)
                    : width(markerText, font: taskMarkerFont(ctx))
                slot = max(natural, EditorMetrics.listIndent(size: ctx.size))
            }
            // Pad the marker so the slot is the same whether it is hidden (drawn glyph) or
            // revealed (raw text). The pad goes on the character before the marker's last (its
            // space), not on the last: TextKit puts a caret in the middle of a kern that follows
            // the character before it (see `BitLayoutFragment.glyphX`), and drops the kern of a
            // line's last character, so a caret after the marker stood half the pad short of the
            // text, and on an empty item (`- `) left of the bullet (M-03).
            if marker.range.count > 0 {
                slotKern = (line.start + marker.range.upperBound - (marker.range.count > 1 ? 2 : 1), slot - natural)
            }
            p.headIndent = indentWidth + slot

        case .ordered:
            // The numeral is right-aligned: its period ends one space before the list's text edge,
            // so 9. and 10. end together and the text after them starts where a bullet's does.
            let prefix = substring(storage, line, 0..<style.contentStart)
            let numeral = width(prefix.trimmingCharacters(in: .whitespaces), font: ctx.font)
            let space = width(" ", font: ctx.font)
            let lead = visualIndent(String(prefix.prefix(while: { $0 == " " || $0 == "\t" })), ctx: ctx)
            let slot = max(numeral + space, EditorMetrics.listIndent(size: ctx.size))
            p.firstLineHeadIndent = slot - numeral - space
            p.headIndent = lead + slot

        case .code, .codeFence, .math, .mathFence, .mathLine:
            p.firstLineHeadIndent = EditorMetrics.codeInset
            p.headIndent = EditorMetrics.codeInset
            p.tailIndent = -EditorMetrics.codeInset
            // Half a line of air after the block; its background stops before it. A little room
            // above the first line (the fence, or its language), inside the background.
            p.paragraphSpacing = edge.contains(.bottom) ? (theme.bodySize * 0.5).rounded() : 0
            if edge.contains(.top) { p.paragraphSpacingBefore = (theme.bodySize * 0.3).rounded() }

        case .blank, .tableRow, .tableDelimiter, .tableAttributes, .image:
            p.paragraphSpacing = 0

        case .paragraph:
            if style.isCaption {
                p.alignment = .center
                p.tailIndent = -max(0, captionTail)
                p.paragraphSpacing = (theme.bodySize * 0.6).rounded()
            }
        }
        return (p, slotKern)
    }

    /// Width of one nesting level: the list indent, so a nested item's mark starts where its parent's text does.
    private func levelWidth(_ ctx: LineContext) -> CGFloat {
        max(width("- ", font: ctx.font), EditorMetrics.bulletSlot(size: ctx.size))
    }

    /// How many levels deep `spaces` leading spaces put a list item: two spaces a level, as print
    /// and share pages count them (`Dialect.listDepth`), so the three spaces an item under "1. "
    /// takes are one level, not one and a half. A single space is half a level.
    private func levels(_ spaces: Int) -> CGFloat { spaces == 1 ? 0.5 : CGFloat(spaces / 2) }

    private func visualIndent(_ leading: String, ctx: LineContext) -> CGFloat {
        guard !leading.isEmpty else { return 0 }
        guard leading.allSatisfy({ $0 == " " }) else { return width(leading, font: ctx.font) }
        return (levels(leading.count) * levelWidth(ctx)).rounded()
    }

    /// The kern that spreads a nested list item's leading spaces over its levels' width.
    private func indentKern(for style: LineStyle, ctx: LineContext, line: MarkdownDocument.Line,
                            storage: NSTextStorage) -> (NSRange, CGFloat)? {
        switch style.block {
        case .bullet(let indent), .task(let indent, _), .ordered(let indent, _):
            guard indent > 0 else { return nil }
        default:
            return nil
        }
        let text = substring(storage, line, 0..<min(line.length, 64))
        let spaces = text.prefix { $0 == " " }.count
        guard spaces > 0, text.dropFirst(spaces).first != "\t" else { return nil }
        let kern = (levels(spaces) * levelWidth(ctx)).rounded() / CGFloat(spaces) - width(" ", font: ctx.font)
        return (NSRange(location: line.start, length: spaces), kern)
    }

    private func isTask(_ kind: MarkerKind) -> Bool { if case .task = kind { return true }; return false }

    private func taskMarkerFont(_ ctx: LineContext) -> PlatformFont {
        if let f = taskFonts[ctx.size] { return f }
        let f = BitFonts.font(.sfPro, size: EditorMetrics.taskMarkerSize(size: ctx.size))
        taskFonts[ctx.size] = f
        return f
    }
    private var taskFonts: [CGFloat: PlatformFont] = [:]

    /// Which ends of its block a code or math line is: an opening fence is the top, a closing
    /// one the bottom, a one-line `$$x$$` both.
    static func blockEdge(of line: MarkdownDocument.Line) -> BlockEdge {
        switch line.style.block {
        case .codeFence:
            if case .fenced = line.startState { return .bottom }
            return .top
        case .mathFence:
            return line.startState == .math ? .bottom : .top
        case .mathLine:
            return [.top, .bottom]
        default:
            return []
        }
    }

    // MARK: - Chips

    /// The digits of a date in its chip: SF, semibold, every digit as wide as the next.
    private func dateFont(_ ctx: LineContext) -> PlatformFont {
        let size = (ctx.size * 0.84).rounded()
        if let f = dateFonts[size] { return f }
        let f = PlatformFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        dateFonts[size] = f
        return f
    }
    private var dateFonts: [CGFloat: PlatformFont] = [:]

    /// Today, and a date in words as its chip shows it. Both are kept: formatting a date costs
    /// tens of microseconds, and a long page of dated tasks asked for each of them at every
    /// restyle (6 ms of the 20,000-word note's open). Today is read again once a minute.
    private func dateWords(_ iso: String, font: PlatformFont) -> (today: String, label: String, width: CGFloat) {
        let minute = Int(Date().timeIntervalSinceReferenceDate / 60)
        if minute != wordsMinute {
            wordsMinute = minute
            let now = DailyNotes.today()
            if now != wordsToday { wordsToday = now; words.removeAll(keepingCapacity: true) }
        }
        if let known = words[iso] { return (wordsToday, known.label, known.width) }
        let label = DailyNotes.dueWords(iso, today: wordsToday)
        let labelWidth = ceil(width(label, font: font))
        words[iso] = (label, labelWidth)
        return (wordsToday, label, labelWidth)
    }
    private var words: [String: (label: String, width: CGFloat)] = [:]
    private var wordsToday = ""
    private var wordsMinute = -1

    /// What a line's chips need from its runs and markers.
    struct ChipPlan {
        /// Hidden markers (by their start) that carry room after them (a kern): a chip's padding.
        var padded: [Int: CGFloat] = [:]
        /// Every highlight on the line (its span, `==` included), and those whose `==` show.
        var highlights: [Range<Int>] = []
        var shownHighlights: [Range<Int>] = []
        /// Date runs (by their start) that read in words.
        var dates = Set<Int>()
        /// Runs (by their start) and markers (by theirs) of a chip the caret is on: its
        /// markers show and are part of the chip.
        var sources: [Int: ChipKind] = [:]
        var sourceMarkers: [Int: ChipKind] = [:]
        /// Characters (line-relative) that get `chipPad` after them: the one before such a chip, and its last.
        var roomAfter: [Int] = []
    }

    /// A chip keeps `EditorMetrics.chipPad` on each side of its text, inside its fill, and that
    /// room is reserved in the line (a kern), never drawn over a neighbour. Before, the fill
    /// reached past the glyphs into whatever stood next to them: the space before a date, or the
    /// `@` the caret had just shown.
    ///
    /// With its markers hidden, the room is a kern on them (a code span's backticks; a date in
    /// words reserves its own). With the caret on it, the markers show inside the chip, and the
    /// room goes before the first of them and after the chip's last character.
    private func chipPlan(_ style: LineStyle, lineSelection: Range<Int>?, opened: Range<Int>?) -> ChipPlan {
        var plan = ChipPlan()
        guard EditorMetrics.reservesChipRoom else { return plan }
        for run in style.runs where !run.range.isEmpty && !run.style.contains(.math) {
            if run.style.contains(.code) {
                let ends = style.markers.filter { $0.kind == .inline
                    && ($0.range.lowerBound == run.range.lowerBound || $0.range.upperBound == run.range.upperBound) }
                if let sel = lineSelection, ends.contains(where: { $0.isRevealed(by: sel, opened: opened) }) {
                    plan.sources[run.range.lowerBound] = .codeSource
                    for m in ends { plan.sourceMarkers[m.range.lowerBound] = .codeSource }
                    plan.roomAfter += [run.range.lowerBound - 1, run.range.upperBound - 1]
                } else {
                    for m in ends { plan.padded[m.range.lowerBound] = EditorMetrics.chipPad }
                }
            } else if run.style.contains(.date) {
                guard let lead = style.markers.first(where: { $0.kind == .inline && $0.range.upperBound == run.range.lowerBound }) else { continue }
                if let sel = lineSelection, lead.isRevealed(by: sel, opened: opened) {
                    plan.sources[run.range.lowerBound] = .dateSource
                    plan.sourceMarkers[lead.range.lowerBound] = .dateSource
                    plan.roomAfter += [lead.range.lowerBound - 1, run.range.upperBound - 1]
                } else if run.range.count == 10 {
                    plan.dates.insert(run.range.lowerBound)
                }
            }
        }
        // Highlights: the stroke runs a little past its text, over the space that is there
        // anyway (no room is reserved: the words keep their own spacing).
        for marker in style.markers where marker.kind == .inline && marker.range.count == 2 {
            guard let span = marker.revealRange, span.lowerBound == marker.range.lowerBound,
                  style.runs.contains(where: { $0.style.contains(.highlight) && $0.range.lowerBound == span.lowerBound }) else { continue }
            plan.highlights.append(span)
            if let sel = lineSelection, marker.isRevealed(by: sel, opened: opened) { plan.shownHighlights.append(span) }
        }
        return plan
    }

    /// A date in words ("Fri, Dec 4", "Tomorrow"): its ISO text collapses, its first character
    /// reserves the chip's width and the fragment draws the chip there. With the caret on it
    /// the ISO text shows, as a chip.
    private func dateChipAttributes(_ iso: String, block: BlockKind, ctx: LineContext,
                                    from attributes: [NSAttributedString.Key: Any]) -> (first: [NSAttributedString.Key: Any], rest: [NSAttributedString.Key: Any]) {
        let font = dateFont(ctx)
        let (today, label, labelWidth) = dateWords(iso, font: font)
        let tone: DateChipDrawing.Tone
        switch block {
        case .task(_, true): tone = .done
        case .task(_, false): tone = iso < today ? .overdue : .accent
        default: tone = .accent
        }
        var rest = attributes
        rest[.font] = BitFonts.hidden
        rest[.foregroundColor] = PlatformColor.clear
        rest[.bitChip] = nil
        rest[.bitDateChip] = DateChipDrawing(label: label, fontSize: font.pointSize, width: labelWidth, tone: tone)
        var first = rest
        first[.kern] = labelWidth + 2 * EditorMetrics.chipPad
        return (first, rest)
    }

    private func substring(_ storage: NSTextStorage, _ line: MarkdownDocument.Line, _ r: Range<Int>) -> String {
        (storage.string as NSString).substring(with: NSRange(location: line.start + r.lowerBound, length: r.count))
    }

    func width(_ s: String, font: PlatformFont) -> CGFloat {
        // Fonts come from BitFonts' cache, so identity is stable (system fonts
        // share one name across weights, so the name is not a usable key).
        let key = "\(ObjectIdentifier(font).hashValue)|\(s)"
        if let w = widths[key] { return w }
        let w = NSAttributedString(string: s, attributes: [.font: font]).size().width
        widths[key] = w
        return w
    }

    // MARK: - Typing attributes

    /// What newly typed text (and Korean marked text) should look like at `caret`.
    /// Never the attributes of a hidden marker, so composing text is never invisible.
    func typingAttributes(in document: MarkdownDocument, caret: Int, storage: NSTextStorage) -> [NSAttributedString.Key: Any] {
        guard !document.lines.isEmpty else { return [:] }
        let index = document.lineIndex(containing: caret)
        let line = document.lines[index]
        let style = line.style
        let ctx = context(for: style)
        var base = ctx.base
        base[.paragraphStyle] = paragraphStyle(for: style, ctx: ctx, line: line, storage: storage).0
        let rel = caret - line.start

        func inMarker(_ i: Int) -> Bool { style.markers.contains { $0.range.contains(i) } }
        func run(at i: Int) -> StyleRun? { style.runs.first { $0.range.contains(i) } }

        var chosen: StyleRun? = nil
        if rel - 1 >= style.contentStart, !inMarker(rel - 1) {
            chosen = run(at: rel - 1)
        } else if let r = run(at: rel), r.range.lowerBound < rel {
            chosen = r
        }
        guard let chosen else { return base }
        var a = attributes(for: chosen.style, payload: chosen.payload, ctx: ctx, base: base)
        a[.bitChip] = nil
        a[.link] = nil
        a[.bitLink] = nil
        a[.bitDate] = nil
        a[.bitURL] = nil
        return a
    }
}
