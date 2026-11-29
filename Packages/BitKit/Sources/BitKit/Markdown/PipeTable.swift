import Foundation

/// A GFM pipe table plus bit's `{: }` attribute line (PLAN §3, D8).
///
/// The text stays the source of truth: the editors show a native table over
/// it and write every change back as plain markdown. `markdown()` never pads
/// columns, so editing one cell changes only that row's line (a clean line
/// merge on another device).
public struct PipeTable: Sendable, Equatable {

    public enum Align: String, Sendable, Equatable { case none = "", left = "l", center = "c", right = "r" }

    /// How a column sorts (Q30: typed columns). `auto` looks at the values.
    public enum ColumnType: String, Sendable, Equatable { case auto = "", text = "t", number = "n", date = "d" }

    public struct Sort: Sendable, Equatable {
        public var column: Int          // 0-based
        public var descending: Bool
        public init(column: Int, descending: Bool) { self.column = column; self.descending = descending }
    }

    public var header: [String]
    public var align: [Align]
    public var rows: [[String]]
    /// Relative column widths (`widths=2,1,1`), or empty for automatic.
    public var widths: [Int] = []
    public var types: [ColumnType] = []
    public var sort: Sort?

    public init(header: [String], align: [Align] = [], rows: [[String]], widths: [Int] = [], types: [ColumnType] = [], sort: Sort? = nil) {
        self.header = header
        self.align = align
        self.rows = rows
        self.widths = widths
        self.types = types
        self.sort = sort
        normalize()
    }

    public var columnCount: Int { header.count }

    /// Every row as wide as the header; alignments and attributes trimmed to fit.
    public mutating func normalize() {
        let n = max(1, header.count)
        if header.isEmpty { header = [""] }
        rows = rows.map { $0.count == n ? $0 : Array(($0 + Array(repeating: "", count: max(0, n - $0.count))).prefix(n)) }
        align = Array((align + Array(repeating: .none, count: max(0, n - align.count))).prefix(n))
        if !widths.isEmpty { widths = Array((widths + Array(repeating: 1, count: max(0, n - widths.count))).prefix(n)) }
        if !types.isEmpty { types = Array((types + Array(repeating: .auto, count: max(0, n - types.count))).prefix(n)) }
        if let s = sort, s.column >= n { sort = nil }
    }

    // MARK: - Parsing

    /// Parses table lines: a header row, a delimiter row, body rows, and an
    /// optional `{: }` line. Nil if the second line isn't a delimiter row.
    public static func parse(_ lines: [String]) -> PipeTable? {
        guard lines.count >= 2, let header = cells(lines[0]), let delim = cells(lines[1]),
              delim.allSatisfy({ $0.contains("-") && $0.allSatisfy { "-: ".contains($0) } }) else { return nil }
        let align: [Align] = delim.map { d in
            let l = d.hasPrefix(":"), r = d.hasSuffix(":")
            return l && r ? .center : r ? .right : l ? .left : .none
        }
        var rows: [[String]] = []
        var table = PipeTable(header: header, align: align, rows: [])
        for line in lines.dropFirst(2) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("{:") {
                table.readAttributes(t)
                break
            }
            guard let r = cells(line) else { break }
            rows.append(r)
        }
        table.rows = rows
        table.normalize()
        return table
    }

    /// The cells of one `| a | b |` line (unescaping `\|`), or nil if it isn't a row.
    public static func cells(_ line: String) -> [String]? {
        var t = Substring(line.trimmingCharacters(in: .whitespaces))
        guard t.first == "|" else { return nil }
        t = t.dropFirst()
        var result: [String] = []
        var cell = ""
        var escaped = false
        for ch in t {
            if escaped {
                if ch != "|" { cell.append("\\") }
                cell.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                result.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(ch)
            }
        }
        if escaped { cell.append("\\") }
        let rest = cell.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { result.append(rest) }      // no closing pipe
        return result.isEmpty ? [""] : result
    }

    mutating func readAttributes(_ line: String) {
        let inner = line.dropFirst(2).dropLast(line.hasSuffix("}") ? 1 : 0)
        for pair in inner.split(separator: " ") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            let values = kv[1].split(separator: ",").map { String($0) }
            switch kv[0] {
            case "widths": widths = values.compactMap { Int($0) }.map { max(1, min(12, $0)) }
            case "align":
                for (i, v) in values.enumerated() where i < align.count { align[i] = Align(rawValue: v) ?? align[i] }
            case "types": types = values.map { ColumnType(rawValue: $0) ?? .auto }
            case "sort":
                let v = kv[1]
                let desc = v.hasSuffix("d")
                if let n = Int(v.filter(\.isNumber)), n >= 1 { sort = Sort(column: n - 1, descending: desc) }
            default: break
            }
        }
    }

    // MARK: - Writing

    /// The table as markdown lines (no trailing newline), attribute line last if any.
    public func markdown() -> String {
        func row(_ cells: [String]) -> String {
            "| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
                .joined(separator: " | ") + " |"
        }
        let delim = "| " + align.map { a -> String in
            switch a {
            case .none: "---"
            case .left: ":---"
            case .center: ":---:"
            case .right: "---:"
            }
        }.joined(separator: " | ") + " |"
        var lines = [row(header), delim] + rows.map(row)
        if let attrs = attributeLine { lines.append(attrs) }
        return lines.joined(separator: "\n")
    }

    /// `{: widths=… types=… sort=…}`, or nil when there's nothing to say.
    public var attributeLine: String? {
        var parts: [String] = []
        if !widths.isEmpty, Set(widths).count > 1 { parts.append("widths=" + widths.map(String.init).joined(separator: ",")) }
        if !types.isEmpty, types.contains(where: { $0 != .auto }) {
            parts.append("types=" + types.map { $0 == .auto ? "a" : $0.rawValue }.joined(separator: ","))
        }
        if let sort { parts.append("sort=\(sort.column + 1)\(sort.descending ? "d" : "a")") }
        return parts.isEmpty ? nil : "{: " + parts.joined(separator: " ") + "}"
    }

    // MARK: - Display order

    /// Row indices in display order (the `sort=` attribute; storage order is untouched).
    public func displayOrder() -> [Int] {
        guard let sort, sort.column < columnCount else { return Array(rows.indices) }
        let type = effectiveType(sort.column)
        func compare(_ x: String, _ y: String) -> ComparisonResult {
            if type == .number, let p = Self.number(x), let q = Self.number(y) {
                return p < q ? .orderedAscending : p > q ? .orderedDescending : .orderedSame
            }
            return x.localizedStandardCompare(y)
        }
        let order = rows.indices.sorted { a, b in
            let x = rows[a][sort.column], y = rows[b][sort.column]
            if x.isEmpty != y.isEmpty { return !x.isEmpty }        // empty cells last, both ways
            switch compare(x, y) {
            case .orderedSame: return a < b
            case .orderedAscending: return !sort.descending
            case .orderedDescending: return sort.descending
            }
        }
        return order
    }

    /// A column's type: as written, or inferred (all non-empty values numeric → number; ISO dates → date).
    public func effectiveType(_ column: Int) -> ColumnType {
        if column < types.count, types[column] != .auto { return types[column] }
        let values = rows.map { $0[column] }.filter { !$0.isEmpty }
        guard !values.isEmpty else { return .text }
        if values.allSatisfy({ Self.number($0) != nil }) { return .number }
        if values.allSatisfy({ $0.range(of: #"^@?\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil }) { return .date }
        return .text
    }

    static func number(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " $€₩£%"))
        return Double(t)
    }
}

/// Where the tables are in a document: a `.tableRow` line followed by a
/// `.tableDelimiter`, then rows, then an optional `{: }` line.
public struct TableBlock: Sendable, Equatable {
    /// Line indices in the document.
    public var lines: Range<Int>
    /// UTF-16 range from the first line's start to the last line's end (no trailing newline).
    public var range: Range<Int>
    public var table: PipeTable
}

extension MarkdownDocument {
    public func tableBlocks(in text: some UTF16Text) -> [TableBlock] {
        Self.blocks(self, 0..<lines.count, text)
    }

    /// The table that line `index` belongs to, if any.
    public func tableBlock(containingLine index: Int, in text: some UTF16Text) -> TableBlock? {
        guard index < lines.count else { return nil }
        switch lines[index].style.block {
        case .tableRow, .tableDelimiter, .tableAttributes: break
        default: return nil
        }
        var start = index
        while start > 0 {
            switch lines[start - 1].style.block {
            case .tableRow, .tableDelimiter: start -= 1
            default: return tableBlocksFrom(start, text).first { $0.lines.contains(index) }
            }
        }
        return tableBlocksFrom(start, text).first { $0.lines.contains(index) }
    }

    private func tableBlocksFrom(_ start: Int, _ text: some UTF16Text) -> [TableBlock] {
        var end = start
        while end < lines.count {
            switch lines[end].style.block {
            case .tableRow, .tableDelimiter, .tableAttributes: end += 1
            default: return Self.blocks(self, start..<end, text)
            }
        }
        return Self.blocks(self, start..<end, text)
    }

    private static func blocks(_ doc: MarkdownDocument, _ r: Range<Int>, _ text: some UTF16Text) -> [TableBlock] {
        var sub: [TableBlock] = []
        var i = r.lowerBound
        while i + 1 < r.upperBound {
            guard case .tableRow = doc.lines[i].style.block, case .tableDelimiter = doc.lines[i + 1].style.block else { i += 1; continue }
            var j = i + 2
            while j < r.upperBound, case .tableRow = doc.lines[j].style.block { j += 1 }
            if j < r.upperBound, case .tableAttributes = doc.lines[j].style.block { j += 1 }
            let strings = (i..<j).map { String(decoding: text.utf16Units(in: doc.lines[$0].range), as: UTF16.self) }
            if let t = PipeTable.parse(strings) {
                sub.append(TableBlock(lines: i..<j, range: doc.lines[i].start..<doc.lines[j - 1].end, table: t))
            }
            i = j
        }
        return sub
    }
}
