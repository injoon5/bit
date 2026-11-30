import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Maps parse results to text attributes.
///
/// Rules (PLAN §8, live preview):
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

    var theme: EditorTheme { didSet { if theme != oldValue { widths.removeAll() } } }

    /// iPhone: bit's own Korean spelling marks (the Mac adds them to the system checker instead).
    var spelling: SpellingMarks?
    /// Extra space after the title for the properties grid (M4).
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

    func context(for style: LineStyle) -> LineContext {
        let block = style.block
        let isTitle = style.isTitle
        // A caption under an image (M7-3): small and secondary.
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
        ]
        if isTitle { base[.kern] = -0.022 * size }
        else if case .heading = block { base[.kern] = -0.012 * size }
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
        /// The first line of a table (D8) or a `bit-view` embed (M4): a view
        /// lies over the `height` it reserves. `id`: the block's number (`.bitBlockID`).
        case overlay(height: CGFloat, id: Int)
        /// Every other line of a table or an embed: collapsed to nothing.
        case overlayRest
        /// The first line of display math (M3) while the caret is outside it:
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
    func apply(line: MarkdownDocument.Line, to storage: NSTextStorage, selection: Range<Int>?, mode: BlockLineMode? = nil, captionTail: CGFloat = 0,
               below: AttachmentDrawing? = nil) {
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
        let (paragraph, slotKern) = paragraphStyle(for: style, ctx: ctx, line: line, storage: storage, captionTail: captionTail)
        base[.paragraphStyle] = paragraph
        switch style.block {
        case .code, .codeFence, .math, .mathFence, .mathLine: base[.bitBlock] = BlockDecoration.code.rawValue
        case .quote: base[.bitBlock] = BlockDecoration.quote.rawValue
        default: break
        }
        storage.setAttributes(base, range: full)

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

        for run in style.runs {
            let range = NSRange(location: line.start + run.range.lowerBound, length: run.range.count)
            storage.setAttributes(attributes(for: run.style, payload: run.payload, ctx: ctx, base: base), range: range)
        }

        let lineSelection = selection.map { ($0.lowerBound - line.start)..<($0.upperBound - line.start) }
        for marker in style.markers {
            let range = NSRange(location: line.start + marker.range.lowerBound, length: marker.range.count)
            let revealed = lineSelection.map { marker.isRevealed(by: $0) } ?? false
            storage.setAttributes(markerAttributes(marker, revealed: revealed, style: style, ctx: ctx,
                                                   base: base, storage: storage, absolute: range),
                                  range: range)
        }
        // Inline math (M3): with the caret away, the source collapses and its
        // first character's kern reserves the formula's width; the fragment
        // draws the formula there. With the caret on it, the source shows.
        for run in style.runs where run.style.contains(.math) {
            guard let latex = run.payload, !run.range.isEmpty else { continue }
            let spanRevealed = lineSelection.map { sel in
                style.markers.contains { $0.revealRange.map { $0.contains(run.range.lowerBound) } == true && $0.isRevealed(by: sel) }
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
    }

    // MARK: - Dividers and footnotes (M4, your note: they only showed in print)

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
            storage.addAttributes([.font: small, .foregroundColor: PlatformColor.bitAccent,
                                   .baselineOffset: (ctx.baselineOffset + ctx.size * 0.32).rounded()],
                                  range: NSRange(location: line.start + id.location, length: id.length))
            if isDefinition, NSMaxRange(whole) < ns.length {
                storage.addAttribute(.kern, value: 4, range: NSRange(location: line.start + NSMaxRange(id), length: 1))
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
        if style.contains(.tag) {
            a[.foregroundColor] = PlatformColor.bitAccent
            #if os(macOS)
            // A click opens the tag's search (M6-6).
            if let payload { a[.link] = EditorLinkURL.tag(payload) }
            #endif
        }
        if style.contains(.link) {
            a[.underlineStyle] = NSUnderlineStyle.single.rawValue
            a[.underlineColor] = PlatformColor.bitTertiary
            if let payload {
                a[.bitLink] = payload
                #if os(macOS)
                // A heading link (M7-1) links its page; the heading is read from `.bitLink` on click.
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
            return a

        case .heading:
            if !theme.hangsHeadingMarkers {
                if !revealed { return collapsed }
                var a = base
                a[.foregroundColor] = PlatformColor.bitTertiary
                a[.font] = BitFonts.font(theme.font, size: ctx.size, weight: .medium)
                return a
            }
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
            // A revealed `>` stands in for the quote bar; drawing both put the
            // bar right under the caret. (The fragment reads .bitBlock at the
            // line's first character, which is this marker.)
            if revealed, case .quote = marker.kind { a[.bitBlock] = nil }
            if !revealed {
                switch marker.kind {
                case .bullet: a[.bitDecoration] = DecorationKind.bullet.rawValue
                case .task(let checked): a[.bitDecoration] = (checked ? DecorationKind.taskDone : .task).rawValue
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
                                storage: NSTextStorage, captionTail: CGFloat = 0) -> (NSParagraphStyle, (Int, CGFloat)?) {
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
                // The properties grid (Q-E, M4) sits in the space after the title.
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
            let natural = width(markerText, font: ctx.font)
            // The slot is sized from the widest spelling of the marker, so
            // `- [x] ` and `- [ ] ` (or `-`, `*`, `+`) line up.
            let slot: CGFloat
            switch marker.kind {
            case .bullet: slot = max(natural, width("- ", font: ctx.font), EditorMetrics.bulletSlot(size: ctx.size))
            case .quote: slot = max(natural, width("> ", font: ctx.font), EditorMetrics.quoteSlot(size: ctx.size))
            default: slot = max(natural, width("- [x] ", font: ctx.font), EditorMetrics.taskSlot(size: ctx.size))
            }
            // Pad the marker's last character so the slot is the same whether
            // the marker is hidden (drawn glyph) or revealed (raw text).
            if marker.range.count > 0 {
                slotKern = (line.start + marker.range.upperBound - 1, slot - natural)
            }
            p.headIndent = indentWidth + slot

        case .ordered:
            let prefix = substring(storage, line, 0..<style.contentStart)
            let natural = width(prefix.trimmingCharacters(in: .whitespaces) + " ", font: ctx.font)
            let lead = visualIndent(String(prefix.prefix(while: { $0 == " " || $0 == "\t" })), ctx: ctx)
            let slot = max(natural, EditorMetrics.orderedSlot(size: ctx.size))
            p.headIndent = lead + slot
            slotKern = (line.start + style.contentStart - 1, slot - natural)

        case .code, .codeFence, .math, .mathFence, .mathLine:
            p.firstLineHeadIndent = EditorMetrics.codeInset
            p.headIndent = EditorMetrics.codeInset
            p.tailIndent = -EditorMetrics.codeInset
            p.paragraphSpacing = 0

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

    /// Width of one nesting level: a bullet slot. Two leading spaces are one level
    /// in bit's markdown (three under an ordered item), so a space is half a slot.
    private func levelWidth(_ ctx: LineContext) -> CGFloat {
        max(width("- ", font: ctx.font), EditorMetrics.bulletSlot(size: ctx.size))
    }

    private func visualIndent(_ leading: String, ctx: LineContext) -> CGFloat {
        guard !leading.isEmpty else { return 0 }
        guard leading.allSatisfy({ $0 == " " }) else { return width(leading, font: ctx.font) }
        return (CGFloat(leading.count) * levelWidth(ctx) / 2).rounded()
    }

    /// The kern that makes each leading space of a nested list item half a slot wide.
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
        let kern = levelWidth(ctx) / 2 - width(" ", font: ctx.font)
        return (NSRange(location: line.start, length: spaces), kern)
    }

    private func isTask(_ kind: MarkerKind) -> Bool { if case .task = kind { return true }; return false }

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
        return a
    }
}
