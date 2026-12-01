import Foundation

/// Parses one line of bit markdown. Pure and allocation-light, so the editor
/// can run it on the main actor for every edited line.
public enum LineParser {

    public static func parse(_ line: [UInt16], state: BlockState, isFirstLine: Bool) -> (LineStyle, BlockState) {
        // Display math: only a `$$` line ends it.
        if case .math = state {
            if isMathFence(line) { return (LineStyle(block: .mathFence, contentStart: line.count), .normal) }
            return (LineStyle(block: .math, contentStart: 0), .math)
        }
        // Inside a fenced block: only a matching fence can end it.
        if case let .fenced(char, count) = state {
            if isFence(line, char: char, minCount: count, closing: true) != nil {
                return (LineStyle(block: .codeFence, contentStart: line.count), .normal)
            }
            return (LineStyle(block: .code, contentStart: 0), state)
        }

        // Title rule: the first line is always the title (H1), with or without `# `.
        if isFirstLine {
            var style = LineStyle(block: .heading(level: 1), isTitle: true)
            if let (_, contentStart) = headingMarker(line) {
                style.contentStart = contentStart
                style.markers.append(HiddenMarker(range: 0..<contentStart, kind: .heading,
                                                  revealRange: 0..<line.count))
            }
            parseInline(line, from: style.contentStart, into: &style)
            return (style, .normal)
        }

        let (indent, p) = leadingIndent(line)
        if p == line.count { return (LineStyle(block: .blank, contentStart: line.count), .normal) }

        // Display math (M3): `$$` alone opens a block; `$$x$$` is one line.
        if indent <= 3, line[p] == A.dollar, p + 1 < line.count, line[p + 1] == A.dollar {
            if isMathFence(line) { return (LineStyle(block: .mathFence, contentStart: line.count), .math) }
            var e = line.count
            while e > p, line[e - 1] == A.space || line[e - 1] == A.tab { e -= 1 }
            if e - p > 4, line[e - 1] == A.dollar, line[e - 2] == A.dollar {
                var style = LineStyle(block: .mathLine, contentStart: 0)
                style.runs = [StyleRun(range: (p + 2)..<(e - 2), style: .math, payload: String(decoding: line[(p + 2)..<(e - 2)], as: UTF16.self))]
                return (style, .normal)
            }
        }

        // An attachment line (M3): only `![name](src)`.
        if indent <= 3, line[p] == A.bang, let (alt, src) = imageLine(line, from: p) {
            var style = LineStyle(block: .image, contentStart: 0)
            let (name, width) = imageName(line, alt)
            style.runs = [StyleRun(range: name, style: .embed, payload: String(decoding: line[src], as: UTF16.self))]
            style.imageWidth = width
            return (style, .image)
        }

        // Tables (D8): rows start with `|`; the `{: }` line only right after one.
        if indent <= 3, line[p] == A.pipe {
            if isTableDelimiter(line, from: p) {
                return (LineStyle(block: .tableDelimiter, contentStart: line.count), .table)
            }
            var style = LineStyle(block: .tableRow, contentStart: 0)
            parseInline(line, from: 0, into: &style)
            return (style, .table)
        }
        if state == .table, indent <= 3, line[p] == A.lbrace, p + 1 < line.count, line[p + 1] == A.colon,
           line.last(where: { $0 != A.space }) == A.rbrace {
            return (LineStyle(block: .tableAttributes, contentStart: line.count), .normal)
        }

        if indent <= 3, let fence = isFence(line, char: nil, minCount: 3, closing: false) {
            return (LineStyle(block: .codeFence, contentStart: line.count), .fenced(char: fence.char, count: fence.count))
        }

        if indent <= 3, let (level, contentStart) = headingMarker(line) {
            var style = LineStyle(block: .heading(level: level), contentStart: contentStart)
            style.markers.append(HiddenMarker(range: 0..<contentStart, kind: .heading, revealRange: 0..<line.count))
            parseInline(line, from: contentStart, into: &style)
            return (style, .normal)
        }

        let c = line[p]
        // Quote: `>` + optional space.
        if c == A.gt, indent <= 3 {
            var contentStart = p + 1
            if contentStart < line.count, line[contentStart] == A.space { contentStart += 1 }
            // `> >`: a quote in a quote, each `>` with its optional space.
            var depth = 1
            while contentStart < line.count, line[contentStart] == A.gt {
                depth += 1
                contentStart += 1
                if contentStart < line.count, line[contentStart] == A.space { contentStart += 1 }
            }
            var style = LineStyle(block: .quote, contentStart: contentStart)
            style.quoteDepth = depth
            style.markers.append(HiddenMarker(range: 0..<contentStart, kind: .quote,
                                              revealRange: 0..<max(0, contentStart - 1)))
            // `[!tip] Title`: a callout's header (when this is its quote's first line; the renderers
            // and the editor decide that, a line doesn't know its neighbours).
            var from = contentStart
            if depth == 1, let (kind, end) = calloutHeader(line, at: contentStart) {
                style.callout = kind
                style.markers.append(HiddenMarker(range: contentStart..<end, kind: .callout, revealRange: contentStart..<end))
                from = end
            }
            parseInline(line, from: from, into: &style)
            return (style, .normal)
        }

        // Bullets and tasks: `-`, `*`, `+` followed by a space.
        if c == A.dash || c == A.star || c == A.plus, p + 1 < line.count, line[p + 1] == A.space {
            // Task: `- [ ] ` / `- [x] `
            if p + 5 <= line.count, line[p + 2] == A.lbracket, line[p + 4] == A.rbracket,
               line[p + 3] == A.space || line[p + 3] == A.x || line[p + 3] == A.X,
               p + 5 == line.count || line[p + 5] == A.space {
                let checked = line[p + 3] != A.space
                let contentStart = min(line.count, p + 6)
                var style = LineStyle(block: .task(indent: indent, checked: checked), contentStart: contentStart)
                style.markers.append(HiddenMarker(range: p..<contentStart, kind: .task(checked: checked),
                                                  revealRange: 0..<max(0, contentStart - 1)))
                parseInline(line, from: contentStart, into: &style)
                return (style, .normal)
            }
            let contentStart = p + 2
            var style = LineStyle(block: .bullet(indent: indent), contentStart: contentStart)
            style.markers.append(HiddenMarker(range: p..<contentStart, kind: .bullet,
                                              revealRange: 0..<max(0, contentStart - 1)))
            parseInline(line, from: contentStart, into: &style)
            return (style, .normal)
        }

        // Ordered: up to 9 digits + `.` or `)` + space. The number stays visible.
        if isDigit(c) {
            var q = p
            var number = 0
            while q < line.count, q - p < 9, isDigit(line[q]) {
                number = number * 10 + Int(line[q] - A.zero)
                q += 1
            }
            if q < line.count, line[q] == A.dot || line[q] == A.rparen,
               q + 1 < line.count, line[q + 1] == A.space {
                let contentStart = q + 2
                var style = LineStyle(block: .ordered(indent: indent, number: number), contentStart: contentStart)
                parseInline(line, from: contentStart, into: &style)
                return (style, .normal)
            }
        }

        var style = LineStyle(block: .paragraph, contentStart: 0)
        parseInline(line, from: 0, into: &style)
        if state == .image { style.isCaption = isWhollyEmphasized(line, style) }
        return (style, .normal)
    }

    /// `[!kind]` at `p` (letters only), an optional `+` or `-` (folded or open, as other apps write
    /// it) and the spaces after: the kind, lowercased, and where the title starts.
    static func calloutHeader(_ line: [UInt16], at p: Int) -> (String, Int)? {
        guard p + 3 < line.count, line[p] == A.lbracket, line[p + 1] == A.bang else { return nil }
        var i = p + 2
        while i < line.count, line[i] < 0x80, isLetter(line[i]) { i += 1 }
        guard i > p + 2, i < line.count, line[i] == A.rbracket else { return nil }
        let kind = String(decoding: line[(p + 2)..<i], as: UTF16.self).lowercased()
        i += 1
        if i < line.count, line[i] == A.plus || line[i] == A.dash { i += 1 }
        while i < line.count, line[i] == A.space || line[i] == A.tab { i += 1 }
        return (kind, i)
    }

    /// `*…*` or `_…_` around the whole line (spaces aside): a caption after an image (M7-3).
    static func isWhollyEmphasized(_ line: [UInt16], _ style: LineStyle) -> Bool {
        guard let p = line.firstIndex(where: { $0 != A.space && $0 != A.tab }),
              let last = line.lastIndex(where: { $0 != A.space && $0 != A.tab }), last - p >= 2 else { return false }
        let span = p..<(last + 1)
        return style.markers.contains { $0.kind == .inline && $0.range == p..<(p + 1) && $0.revealRange == span }
            && style.runs.allSatisfy { $0.style.contains(.emphasis) }
    }

    /// An image's alt split into its name and an Obsidian width (`name|320`, `name|320x200`; M7-3).
    static func imageName(_ line: [UInt16], _ alt: Range<Int>) -> (Range<Int>, Int?) {
        guard let bar = alt.last(where: { line[$0] == A.pipe }) else { return (alt, nil) }
        var i = bar + 1
        var width = 0
        while i < alt.upperBound, isDigit(line[i]), i - bar <= 5 { width = width * 10 + Int(line[i] - A.zero); i += 1 }
        guard i > bar + 1, width > 0 else { return (alt, nil) }
        if i < alt.upperBound {
            guard line[i] == A.x || line[i] == A.X else { return (alt, nil) }
            var j = i + 1
            while j < alt.upperBound, isDigit(line[j]) { j += 1 }
            guard j == alt.upperBound, j > i + 1 else { return (alt, nil) }
        }
        return (alt.lowerBound..<bar, width)
    }

    // MARK: - Block helpers

    /// Leading indentation in columns (tab = 4) and the index of the first non-space.
    static func leadingIndent(_ line: [UInt16]) -> (Int, Int) {
        var columns = 0
        var i = 0
        while i < line.count {
            if line[i] == A.space { columns += 1 } else if line[i] == A.tab { columns += 4 } else { break }
            i += 1
        }
        return (columns, i)
    }

    /// `#{1,6}` followed by a space (or end of line), after up to 3 spaces.
    /// Returns the level and where content starts.
    static func headingMarker(_ line: [UInt16]) -> (Int, Int)? {
        var i = 0
        while i < line.count, i < 3, line[i] == A.space { i += 1 }
        var level = 0
        while i < line.count, line[i] == A.hash, level < 7 { level += 1; i += 1 }
        guard (1...6).contains(level) else { return nil }
        if i == line.count { return (level, i) }
        guard line[i] == A.space || line[i] == A.tab else { return nil }
        while i < line.count, line[i] == A.space || line[i] == A.tab { i += 1 }
        return (level, i)
    }

    static func isFence(_ line: [UInt16], char: UInt16?, minCount: Int, closing: Bool) -> (char: UInt16, count: Int)? {
        var i = 0
        while i < line.count, i < 3, line[i] == A.space { i += 1 }
        guard i < line.count else { return nil }
        let c = line[i]
        guard c == A.backtick || c == A.tilde else { return nil }
        if let char, c != char { return nil }
        var count = 0
        while i < line.count, line[i] == c { count += 1; i += 1 }
        guard count >= minCount else { return nil }
        if closing {
            // A closing fence may only be followed by whitespace.
            while i < line.count {
                if line[i] != A.space && line[i] != A.tab { return nil }
                i += 1
            }
        } else if c == A.backtick {
            // An opening backtick fence's info string may not contain backticks.
            while i < line.count { if line[i] == A.backtick { return nil }; i += 1 }
        }
        return (c, count)
    }

    /// `![alt](src)` and nothing else (trailing spaces allowed): the alt and src ranges.
    static func imageLine(_ line: [UInt16], from p: Int) -> (Range<Int>, Range<Int>)? {
        guard p + 1 < line.count, line[p + 1] == A.lbracket else { return nil }
        var i = p + 2
        while i < line.count, line[i] != A.rbracket { i += 1 }
        guard i + 1 < line.count, line[i + 1] == A.lparen else { return nil }
        let alt = (p + 2)..<i
        var j = i + 2
        while j < line.count, line[j] != A.rparen, line[j] != A.space { j += 1 }
        guard j < line.count, line[j] == A.rparen, j > i + 2 else { return nil }
        var k = j + 1
        while k < line.count, line[k] == A.space || line[k] == A.tab { k += 1 }
        return k == line.count ? (alt, (i + 2)..<j) : nil
    }

    /// A line that is only `$$` (and spaces).
    static func isMathFence(_ line: [UInt16]) -> Bool {
        let t = line.filter { $0 != A.space && $0 != A.tab }
        return t.count == 2 && t[0] == A.dollar && t[1] == A.dollar
    }

    /// Inline content only (a table cell): no block markers, `- ` is text.
    public static func inline(_ line: [UInt16]) -> LineStyle {
        var style = LineStyle(block: .paragraph)
        parseInline(line, from: 0, into: &style)
        return style
    }

    /// `| --- | :---: | --: |`: pipes, dashes, colons and spaces, at least one dash per cell.
    static func isTableDelimiter(_ line: [UInt16], from p: Int) -> Bool {
        var cells = 0, dashes = 0, sawPipe = false
        for c in line[p...] {
            switch c {
            case A.pipe:
                if dashes > 0 { cells += 1 } else if sawPipe && cells > 0 { return false }
                dashes = 0
                sawPipe = true
            case A.dash: dashes += 1
            case A.colon, A.space, A.tab: break
            default: return false
            }
        }
        if dashes > 0 { cells += 1 }
        return cells > 0
    }

    // MARK: - Inline

    private struct Delimiter {
        var pos: Int
        var char: UInt16
        var count: Int
        var canOpen: Bool
        var canClose: Bool
        var active = true
    }

    private struct Interval {
        var range: Range<Int>
        var style: InlineStyle
        var payload: String?
    }

    static func parseInline(_ line: [UInt16], from start: Int, into style: inout LineStyle) {
        guard start < line.count else { return }
        var protected = [Bool](repeating: false, count: line.count)
        var intervals: [Interval] = []
        var markers: [HiddenMarker] = []

        func protect(_ r: Range<Int>) { for k in r { protected[k] = true } }

        // 1. Code spans (highest precedence).
        var i = start
        while i < line.count {
            if line[i] == A.backslash { i += 2; continue }
            guard line[i] == A.backtick else { i += 1; continue }
            var n = 0
            while i + n < line.count, line[i + n] == A.backtick { n += 1 }
            // Find a closing run of exactly n backticks.
            var j = i + n
            var closeAt: Int? = nil
            while j < line.count {
                if line[j] == A.backtick {
                    var m = 0
                    while j + m < line.count, line[j + m] == A.backtick { m += 1 }
                    if m == n { closeAt = j; break }
                    j += m
                } else { j += 1 }
            }
            if let closeAt, closeAt > i + n {
                let span = i..<(closeAt + n)
                intervals.append(Interval(range: span, style: .code))
                markers.append(HiddenMarker(range: i..<(i + n), kind: .inline, revealRange: span))
                markers.append(HiddenMarker(range: closeAt..<(closeAt + n), kind: .inline, revealRange: span))
                protect(span)
                i = closeAt + n
            } else {
                i += n
            }
        }

        // 1b. Inline math `$…$` (M3): a non-space after the opening `$`, a
        // non-space before the closing one, no digit right after it (so
        // "$5 and $10" stays text), never `$$`.
        i = start
        while i < line.count {
            guard !protected[i], line[i] == A.dollar else { i += 1; continue }
            if i > start, line[i - 1] == A.backslash { i += 1; continue }
            guard i + 1 < line.count, line[i + 1] != A.dollar, !isWhitespace(line[i + 1]) else { i += 2; continue }
            var j = i + 1
            var close: Int? = nil
            while j < line.count {
                if protected[j] { break }
                if line[j] == A.backslash { j += 2; continue }
                if line[j] == A.dollar {
                    if !isWhitespace(line[j - 1]), !(j + 1 < line.count && isDigit(line[j + 1])), !(j + 1 < line.count && line[j + 1] == A.dollar) { close = j }
                    break
                }
                j += 1
            }
            guard let close else { i += 1; continue }
            let span = i..<(close + 1)
            intervals.append(Interval(range: (i + 1)..<close, style: .math, payload: String(decoding: line[(i + 1)..<close], as: UTF16.self)))
            markers.append(HiddenMarker(range: i..<(i + 1), kind: .inline, revealRange: span))
            markers.append(HiddenMarker(range: close..<(close + 1), kind: .inline, revealRange: span))
            protect(span)
            i = close + 1
        }

        // 2. Page links and embeds: `[[Title|p:id]]`, `![[Title|p:id]]`.
        i = start
        while i + 1 < line.count {
            guard !protected[i], line[i] == A.lbracket, line[i + 1] == A.lbracket else { i += 1; continue }
            let isEmbed = i > start && line[i - 1] == A.bang && !protected[i - 1]
            let open = isEmbed ? i - 1 : i
            var j = i + 2
            var close: Int? = nil
            while j + 1 < line.count {
                if protected[j] { break }
                if line[j] == A.rbracket && line[j + 1] == A.rbracket { close = j; break }
                if line[j] == A.lbracket && line[j + 1] == A.lbracket { break }
                j += 1
            }
            guard let close, close > i + 2 else { i += 2; continue }
            let inner = (i + 2)..<close
            let span = open..<(close + 2)
            var titleEnd = close
            var payload: String? = nil
            if let bar = inner.last(where: { line[$0] == A.pipe }), bar + 2 < close,
               line[bar + 1] == A.p, line[bar + 2] == A.colon {
                titleEnd = bar
                payload = String(decoding: line[(bar + 1)..<close], as: UTF16.self)
                markers.append(HiddenMarker(range: bar..<close, kind: .linkTarget, revealRange: nil))
            }
            markers.append(HiddenMarker(range: open..<(i + 2), kind: .inline, revealRange: span))
            markers.append(HiddenMarker(range: close..<(close + 2), kind: .inline, revealRange: span))
            if titleEnd > i + 2 {
                intervals.append(Interval(range: (i + 2)..<titleEnd,
                                          style: isEmbed ? [.link, .embed] : .link, payload: payload))
            }
            protect(span)
            i = close + 2
        }

        // 2b. Web links: `[text](https://…)`. The text is the link; `[` and `](url)` hide. What
        // is inside the text is parsed as usual (a link's text can be bold).
        i = start
        while i < line.count {
            guard !protected[i], line[i] == A.lbracket else { i += 1; continue }
            if i > start, line[i - 1] == A.backslash { i += 1; continue }
            var j = i + 1
            while j < line.count, line[j] != A.rbracket, line[j] != A.lbracket { j += 1 }
            guard j < line.count, line[j] == A.rbracket, !protected[j], j > i + 1,
                  j + 1 < line.count, line[j + 1] == A.lparen, isWebURL(line, at: j + 2) else { i += 1; continue }
            var k = j + 2
            while k < line.count, line[k] != A.rparen, !isWhitespace(line[k]) { k += 1 }
            guard k < line.count, line[k] == A.rparen else { i = j + 1; continue }
            let span = i..<(k + 1)
            intervals.append(Interval(range: (i + 1)..<j, style: .url, payload: String(decoding: line[(j + 2)..<k], as: UTF16.self)))
            markers.append(HiddenMarker(range: i..<(i + 1), kind: .inline, revealRange: span))
            markers.append(HiddenMarker(range: j..<(k + 1), kind: .inline, revealRange: span))
            protect(i..<(i + 1))
            protect(j..<(k + 1))
            i = k + 1
        }

        // 2c. `==highlight==` and `~~strike~~`: the marks hide, and what is between them is
        // parsed as usual.
        for (mark, markStyle) in [(A.equals, InlineStyle.highlight), (A.tilde, InlineStyle.strike)] {
            i = start
            while i + 2 < line.count {
                guard !protected[i], !protected[i + 1], line[i] == mark, line[i + 1] == mark,
                      line[i + 2] != mark, !isWhitespace(line[i + 2]), !(i > start && line[i - 1] == mark) else { i += 1; continue }
                var j = i + 3
                var close: Int? = nil
                while j + 1 < line.count {
                    if !protected[j], !protected[j + 1], line[j] == mark, line[j + 1] == mark, !isWhitespace(line[j - 1]),
                       !(j + 2 < line.count && line[j + 2] == mark) {
                        close = j
                        break
                    }
                    j += 1
                }
                guard let close else { i += 2; continue }
                let span = i..<(close + 2)
                intervals.append(Interval(range: span, style: markStyle))
                markers.append(HiddenMarker(range: i..<(i + 2), kind: .inline, revealRange: span))
                markers.append(HiddenMarker(range: close..<(close + 2), kind: .inline, revealRange: span))
                protect(i..<(i + 2))
                protect(close..<(close + 2))
                i = close + 2
            }
        }

        // 3. Dates, tags, and emphasis delimiters in one pass.
        var delimiters: [Delimiter] = []
        i = start
        while i < line.count {
            if protected[i] { i += 1; continue }
            let c = line[i]
            if c == A.backslash, i + 1 < line.count, isASCIIPunct(line[i + 1]) {
                i += 2
                continue
            }
            let prev: UInt16? = i > start ? line[i - 1] : nil
            if c == A.at, prev.map({ !isAlnum($0) }) ?? true, let end = dateEnd(line, at: i + 1) {
                let span = i..<end
                markers.append(HiddenMarker(range: i..<(i + 1), kind: .inline, revealRange: span))
                intervals.append(Interval(range: (i + 1)..<end, style: .date,
                                          payload: String(decoding: line[(i + 1)..<end], as: UTF16.self)))
                protect(span)
                i = end
                continue
            }
            if c == A.hash, prev.map({ isWhitespace($0) || $0 == A.lparen }) ?? true,
               i + 1 < line.count, isTagStart(line[i + 1]) {
                var end = i + 2
                while end < line.count, !protected[end], isTagChar(line[end]) { end += 1 }
                intervals.append(Interval(range: i..<end, style: .tag,
                                          payload: String(decoding: line[(i + 1)..<end], as: UTF16.self)))
                protect(i..<end)
                i = end
                continue
            }
            if c == A.star || c == A.underscore {
                var n = 0
                while i + n < line.count, line[i + n] == c, !protected[i + n] { n += 1 }
                let before: UInt16 = i > start ? line[i - 1] : A.space
                let after: UInt16 = i + n < line.count ? line[i + n] : A.space
                let beforeWS = isWhitespace(before), afterWS = isWhitespace(after)
                let beforeP = isPunct(before), afterP = isPunct(after)
                let left = !afterWS && (!afterP || beforeWS || beforeP)
                let right = !beforeWS && (!beforeP || afterWS || afterP)
                let canOpen = c == A.star ? left : left && (!right || beforeP)
                let canClose = c == A.star ? right : right && (!left || afterP)
                if canOpen || canClose {
                    delimiters.append(Delimiter(pos: i, char: c, count: n, canOpen: canOpen, canClose: canClose))
                }
                i += n
                continue
            }
            i += 1
        }

        // 4. Match emphasis delimiters (simplified CommonMark "process emphasis").
        var ci = 0
        while ci < delimiters.count {
            guard delimiters[ci].active, delimiters[ci].canClose, delimiters[ci].count > 0 else { ci += 1; continue }
            var oi = ci - 1
            var found = -1
            while oi >= 0 {
                let o = delimiters[oi]
                if o.active, o.canOpen, o.count > 0, o.char == delimiters[ci].char {
                    // Rule of three (CommonMark 6.2, rule 9).
                    let bothCan = (o.canClose || delimiters[ci].canOpen)
                    if !(bothCan && (o.count + delimiters[ci].count) % 3 == 0 && !(o.count % 3 == 0 && delimiters[ci].count % 3 == 0)) {
                        found = oi
                        break
                    }
                }
                oi -= 1
            }
            if found < 0 {
                if !delimiters[ci].canOpen { delimiters[ci].active = false }
                ci += 1
                continue
            }
            let use = (delimiters[ci].count >= 2 && delimiters[found].count >= 2) ? 2 : 1
            let openEnd = delimiters[found].pos + delimiters[found].count
            let openMarker = (openEnd - use)..<openEnd
            let closeMarker = delimiters[ci].pos..<(delimiters[ci].pos + use)
            let span = openMarker.lowerBound..<closeMarker.upperBound
            intervals.append(Interval(range: span, style: use == 2 ? .strong : .emphasis))
            markers.append(HiddenMarker(range: openMarker, kind: .inline, revealRange: span))
            markers.append(HiddenMarker(range: closeMarker, kind: .inline, revealRange: span))
            delimiters[found].count -= use
            delimiters[ci].pos += use
            delimiters[ci].count -= use
            for k in (found + 1)..<ci { delimiters[k].active = false }
            if delimiters[ci].count == 0 { ci += 1 }
        }

        style.runs = flatten(intervals)
        markers.sort { $0.range.lowerBound < $1.range.lowerBound }
        style.markers.append(contentsOf: markers)
    }

    /// Turns possibly-nested intervals into sorted, non-overlapping runs that
    /// carry the union of styles covering them.
    private static func flatten(_ intervals: [Interval]) -> [StyleRun] {
        guard !intervals.isEmpty else { return [] }
        if intervals.count == 1 {
            return [StyleRun(range: intervals[0].range, style: intervals[0].style, payload: intervals[0].payload)]
        }
        var bounds = Set<Int>()
        for iv in intervals { bounds.insert(iv.range.lowerBound); bounds.insert(iv.range.upperBound) }
        let sorted = bounds.sorted()
        var runs: [StyleRun] = []
        for k in 0..<(sorted.count - 1) {
            let r = sorted[k]..<sorted[k + 1]
            var s: InlineStyle = []
            var payload: String? = nil
            for iv in intervals where iv.range.lowerBound <= r.lowerBound && iv.range.upperBound >= r.upperBound {
                s.formUnion(iv.style)
                if iv.payload != nil { payload = iv.payload }
            }
            guard !s.isEmpty else { continue }
            if var last = runs.last, last.range.upperBound == r.lowerBound, last.style == s, last.payload == payload {
                last.range = last.range.lowerBound..<r.upperBound
                runs[runs.count - 1] = last
            } else {
                runs.append(StyleRun(range: r, style: s, payload: payload))
            }
        }
        return runs
    }

    /// `http://` or `https://` at `i`.
    static func isWebURL(_ line: [UInt16], at i: Int) -> Bool {
        for prefix in ["https://", "http://"] {
            let units = Array(prefix.utf16)
            if i + units.count < line.count, Array(line[i..<(i + units.count)]) == units { return true }
        }
        return false
    }

    /// `YYYY-MM-DD` starting at `i`, not followed by an alphanumeric. Returns the end index.
    private static func dateEnd(_ line: [UInt16], at i: Int) -> Int? {
        guard isISODate(line, at: i) else { return nil }
        if i + 10 < line.count, isAlnum(line[i + 10]) { return nil }
        return i + 10
    }

    /// `YYYY-MM-DD` (ASCII digits) starting at `i`.
    static func isISODate(_ line: [UInt16], at i: Int) -> Bool {
        guard i + 10 <= line.count else { return false }
        for k in 0..<10 {
            let c = line[i + k]
            if k == 4 || k == 7 { if c != A.dash { return false } } else if !isDigit(c) { return false }
        }
        return true
    }

    /// The whole string is a `YYYY-MM-DD` date.
    static func isISODate(_ s: some StringProtocol) -> Bool {
        let u = Array(s.utf16)
        return u.count == 10 && isISODate(u, at: 0)
    }

    // MARK: - Character classes

    @inline(__always) static func isDigit(_ c: UInt16) -> Bool { c >= A.zero && c <= A.nine }

    static func isAlnum(_ c: UInt16) -> Bool {
        if c < 0x80 { return isDigit(c) || (c | 0x20 >= 0x61 && c | 0x20 <= 0x7A) }
        return isLetter(c)
    }

    static func isLetter(_ c: UInt16) -> Bool {
        if c < 0x80 { return c | 0x20 >= 0x61 && c | 0x20 <= 0x7A }
        if c >= 0xD800 && c <= 0xDFFF { return false }
        guard let s = Unicode.Scalar(c) else { return false }
        return s.properties.isAlphabetic
    }

    static func isTagStart(_ c: UInt16) -> Bool { isLetter(c) || c == A.underscore }
    static func isTagChar(_ c: UInt16) -> Bool {
        isLetter(c) || isDigit(c) || c == A.underscore || c == A.dash || c == A.slash
    }

    static func isWhitespace(_ c: UInt16) -> Bool {
        c == A.space || c == A.tab || c == 0x0A || c == 0x0D || c == 0xA0 || c == 0x3000 || (c >= 0x2000 && c <= 0x200A)
    }

    static func isASCIIPunct(_ c: UInt16) -> Bool {
        (c >= 0x21 && c <= 0x2F) || (c >= 0x3A && c <= 0x40) || (c >= 0x5B && c <= 0x60) || (c >= 0x7B && c <= 0x7E)
    }

    static func isPunct(_ c: UInt16) -> Bool {
        if c < 0x80 { return isASCIIPunct(c) }
        if c >= 0xD800 && c <= 0xDFFF { return false }
        guard let s = Unicode.Scalar(c) else { return false }
        switch s.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default:
            return false
        }
    }
}

/// ASCII code units used by the parser.
enum A {
    static let tab: UInt16 = 0x09
    static let newline: UInt16 = 0x0A
    static let space: UInt16 = 0x20
    static let bang: UInt16 = 0x21
    static let hash: UInt16 = 0x23
    static let lparen: UInt16 = 0x28
    static let rparen: UInt16 = 0x29
    static let star: UInt16 = 0x2A
    static let plus: UInt16 = 0x2B
    static let dash: UInt16 = 0x2D
    static let dot: UInt16 = 0x2E
    static let slash: UInt16 = 0x2F
    static let zero: UInt16 = 0x30
    static let nine: UInt16 = 0x39
    static let colon: UInt16 = 0x3A
    static let equals: UInt16 = 0x3D
    static let dollar: UInt16 = 0x24
    static let gt: UInt16 = 0x3E
    static let at: UInt16 = 0x40
    static let X: UInt16 = 0x58
    static let lbracket: UInt16 = 0x5B
    static let lbrace: UInt16 = 0x7B
    static let rbrace: UInt16 = 0x7D
    static let backslash: UInt16 = 0x5C
    static let rbracket: UInt16 = 0x5D
    static let underscore: UInt16 = 0x5F
    static let backtick: UInt16 = 0x60
    static let p: UInt16 = 0x70
    static let x: UInt16 = 0x78
    static let pipe: UInt16 = 0x7C
    static let tilde: UInt16 = 0x7E
}
