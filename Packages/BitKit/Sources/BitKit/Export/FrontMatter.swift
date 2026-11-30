import Foundation

/// Front matter in a markdown file (M6-7): the YAML block between `---`
/// lines at the top. A subset: `key: value` scalars, quoted strings, inline
/// `[a, b]` and block `- a` lists, booleans, numbers, ISO dates and
/// date-times, `|`/`>` blocks. Whatever it can't read is text, never an error.
public enum FrontMatter {

    public enum Value: Sendable, Hashable {
        case text(String)
        /// A quoted string: never read as a number, date or boolean.
        case quoted(String)
        case bool(Bool)
        case number(Double)
        /// `2026-12-03`
        case date(String)
        /// `2026-12-03T09:30:00Z`, `2026-12-03 09:30`
        case dateTime(String)
        case list([String])
        case null
    }

    public struct Field: Sendable, Hashable {
        public var key: String
        public var value: Value
    }

    /// The fields in order, and the text after the block (all of it when there's none).
    public static func parse(_ text: String) -> (fields: [Field], body: String) {
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.indices.dropFirst().first(where: { ["---", "..."].contains(lines[$0].trimmingCharacters(in: .whitespaces)) })
        else { return ([], text) }
        let body = lines[(end + 1)...].joined(separator: "\n")
        var fields: [Field] = []
        var i = 1
        while i < end {
            let line = lines[i]
            i += 1
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty, !line.hasPrefix("#"), !line.hasPrefix(" "), !line.hasPrefix("\t"),
                  let (key, rest) = splitKey(line) else { continue }
            if rest.isEmpty {
                // A block list (`- a` lines), or nothing.
                var items: [String] = []
                while i < end, let item = listItem(lines[i]) { items.append(item); i += 1 }
                fields.append(Field(key: key, value: items.isEmpty ? .null : .list(items)))
            } else if rest == "|" || rest == ">" || rest.hasPrefix("|-") || rest.hasPrefix(">-") {
                var block: [String] = []
                while i < end, lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") || lines[i].isEmpty {
                    block.append(lines[i].trimmingCharacters(in: .whitespaces)); i += 1
                }
                let joined = block.joined(separator: rest.hasPrefix("|") ? "\n" : " ").trimmingCharacters(in: .whitespacesAndNewlines)
                fields.append(Field(key: key, value: .text(joined)))
            } else {
                fields.append(Field(key: key, value: scalarOrList(rest)))
            }
        }
        return (fields, body)
    }

    /// `key: rest` (a key may be quoted).
    private static func splitKey(_ line: String) -> (String, String)? {
        if let q = line.first, q == "\"" || q == "'" {
            guard let close = line.dropFirst().firstIndex(of: q) else { return nil }
            let key = String(line[line.index(after: line.startIndex)..<close])
            let after = line[line.index(after: close)...].drop { $0 == " " }
            guard after.first == ":" else { return nil }
            return (unescape(key, quote: q), stripComment(String(after.dropFirst())).trimmingCharacters(in: .whitespaces))
        }
        guard let colon = line.range(of: ": ") ?? (line.hasSuffix(":") ? line.range(of: ":", options: .backwards) : nil) else { return nil }
        let key = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        return (key, stripComment(String(line[colon.upperBound...])).trimmingCharacters(in: .whitespaces))
    }

    /// ` # comment` after an unquoted value.
    private static func stripComment(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let f = t.first, f != "\"", f != "'", f != "[", let r = t.range(of: " #") else { return t }
        return String(t[..<r.lowerBound])
    }

    private static func listItem(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t == "-" || t.hasPrefix("- ") else { return nil }
        return string(stripComment(String(t.dropFirst())).trimmingCharacters(in: .whitespaces))
    }

    private static func scalarOrList(_ s: String) -> Value {
        if s.hasPrefix("["), s.hasSuffix("]") {
            // `[[Title]]` alone is one link, not a list.
            let inner = s.dropFirst(2).dropLast(2)
            let oneLink = s.hasPrefix("[[") && s.hasSuffix("]]") && !inner.contains("[[") && !inner.contains("]]")
            if !oneLink { return .list(splitList(String(s.dropFirst().dropLast())).map(string).filter { !$0.isEmpty }) }
        }
        return scalar(s)
    }

    static func scalar(_ s: String) -> Value {
        if let q = s.first, (q == "\"" || q == "'"), s.count >= 2, s.last == q {
            return .quoted(unescape(String(s.dropFirst().dropLast()), quote: q))
        }
        switch s {
        case "", "~", "null", "Null", "NULL": return .null
        case "true", "True", "TRUE": return .bool(true)
        case "false", "False", "FALSE": return .bool(false)
        default: break
        }
        if s.wholeMatch(of: /[-+]?(\d+(\.\d*)?|\.\d+)([eE][-+]?\d+)?/) != nil, let n = Double(s) { return .number(n) }
        if LineParser.isISODate(s) { return .date(s) }
        if s.count > 10, LineParser.isISODate(String(s.prefix(10))), s.wholeMatch(of: /\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}.*/) != nil { return .dateTime(s) }
        return .text(s)
    }

    /// A list item or a value as plain text (quotes removed).
    private static func string(_ s: String) -> String {
        switch scalar(s) {
        case .quoted(let t), .text(let t), .date(let t), .dateTime(let t): t
        case .bool(let b): b ? "true" : "false"
        case .number(let n): PropValue.format(n)
        case .null: ""
        case .list(let l): l.joined(separator: ", ")
        }
    }

    /// `a, "b, c", [[d]]` → its items, commas inside quotes or `[[…]]` kept.
    private static func splitList(_ s: String) -> [String] {
        var items: [String] = []
        var current = ""
        var quote: Character?
        var depth = 0
        for c in s {
            if let q = quote {
                current.append(c)
                if c == q { quote = nil }
                continue
            }
            switch c {
            case "\"", "'" where current.trimmingCharacters(in: .whitespaces).isEmpty: quote = c; current.append(c)
            case "[": depth += 1; current.append(c)
            case "]": depth -= 1; current.append(c)
            case "," where depth == 0: items.append(current.trimmingCharacters(in: .whitespaces)); current = ""
            default: current.append(c)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { items.append(current.trimmingCharacters(in: .whitespaces)) }
        return items
    }

    private static func unescape(_ s: String, quote: Character) -> String {
        guard quote == "\"" else { return s.replacingOccurrences(of: "''", with: "'") }
        var out = ""
        var escaped = false
        for c in s {
            if escaped {
                switch c { case "n": out.append("\n"); case "t": out.append("\t"); default: out.append(c) }
                escaped = false
            } else if c == "\\" { escaped = true } else { out.append(c) }
        }
        return out
    }

    // MARK: - Into a page

    /// A page made from a markdown file: its body and properties (by name, in
    /// the file's order) and the settings a bit export writes.
    public struct Imported: Sendable {
        public var body: String
        public var props: [(name: String, value: PropValue)]
        public var icon: String?
        public var iconColor: String?
        public var font: String?
        public var width: String?
    }

    /// What a bit export writes besides properties (`MarkdownExporter.frontMatter`):
    /// read as page settings only in a file that has an `id:` (one of ours).
    static let exportKeys: Set<String> = ["id", "kind", "date", "created", "updated", "icon", "color", "pinned", "font", "width"]

    /// Reads a file: `title:` becomes the title line when the body has none
    /// (else `fallbackTitle`, the file's name); `aliases:` the Aliases
    /// property, `tags:` the Tags property; every other key a property, its
    /// type inferred (`types[name]`, the vault's or a collection's type, wins).
    /// `resolve` finds a page by title for `[[Title]]` values.
    public static func page(from text: String, fallbackTitle: String? = nil, types: [String: PropType] = [:],
                            resolve: (String) -> PageRef? = { _ in nil }) -> Imported {
        let (fields, rawBody) = parse(PageText.nfc(text))
        var body = String(rawBody.drop { $0 == "\n" })
        let ours = fields.contains { $0.key == "id" }
        var result = Imported(body: "", props: [])
        var title: String?
        for f in fields {
            let lower = f.key.lowercased()
            if ours, exportKeys.contains(f.key) {
                let s = string(f.value)
                switch f.key {
                case "icon": result.icon = s.isEmpty ? nil : s
                case "color": result.iconColor = IconColor(rawValue: s) != nil ? s : nil
                case "font": result.font = s.isEmpty ? nil : s
                case "width": result.width = s.isEmpty ? nil : s
                default: break
                }
                continue
            }
            if lower == "title" { title = string(f.value); continue }
            if f.value == .null { continue }
            if lower == "aliases" || lower == "alias" || lower == "tags" || lower == "tag" {
                let items = list(f.value).map { lower.hasPrefix("tag") && $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }.filter { !$0.isEmpty }
                guard !items.isEmpty else { continue }
                let name = f.key == lower ? (lower.hasPrefix("tag") ? "Tags" : "Aliases") : f.key
                result.props.append((name, .multi(items)))
                continue
            }
            var value = infer(f.value, resolve: resolve)
            if let type = types[f.key] ?? types.first(where: { $0.key.lowercased() == lower })?.value, type != value.type {
                let coerced = value.coerced(to: type)
                if !coerced.isEmpty || coerced.type == .checkbox { value = coerced }
            }
            result.props.append((f.key, value))
        }
        // A title line is a heading on the first line; without one, the title (or the file's name) becomes it.
        let first = body.prefix { $0 != "\n" }
        let hasTitleLine = first.wholeMatch(of: /#{1,6}[ \t]+\S.*/) != nil
        if !hasTitleLine, let t = [title, fallbackTitle].compactMap({ $0?.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
            body = "# " + t.replacingOccurrences(of: "\n", with: " ") + "\n" + (body.isEmpty ? "" : "\n" + body)
        }
        result.body = body
        return result
    }

    private static func string(_ v: Value) -> String {
        switch v {
        case .text(let s), .quoted(let s), .date(let s), .dateTime(let s): s
        case .bool(let b): b ? "true" : "false"
        case .number(let n): PropValue.format(n)
        case .list(let l): l.joined(separator: ", ")
        case .null: ""
        }
    }

    private static func list(_ v: Value) -> [String] {
        switch v {
        case .list(let l): l
        case .null: []
        default: string(v).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
    }

    /// A value's type, inferred (M6-7): a list is a multi-select (a page link
    /// when every item is a `[[Title]]` that resolves), a boolean a checkbox,
    /// a number a number, an ISO date (or date-time: its day) a date, an
    /// http(s) address a URL, a `[[Title]]` that resolves a page link; else text.
    static func infer(_ v: Value, resolve: (String) -> PageRef?) -> PropValue {
        func link(_ s: String) -> PageRef? {
            if let ref = PageRef(markdown: s) { return ref }
            guard s.hasPrefix("[["), s.hasSuffix("]]") else { return nil }
            let inner = s.dropFirst(2).dropLast(2)
            let title = inner.split(separator: "|", maxSplits: 1).first.map(String.init) ?? String(inner)
            return resolve(title.trimmingCharacters(in: .whitespaces))
        }
        switch v {
        case .bool(let b): return .checkbox(b)
        case .number(let n): return .number(n)
        case .date(let d): return .date(d)
        case .dateTime(let d): return .date(String(d.prefix(10)))
        case .list(let items):
            let refs = items.map(link)
            if !items.isEmpty, refs.allSatisfy({ $0 != nil }) { return .pages(refs.compactMap { $0 }) }
            return .multi(items)
        case .null: return .text("")
        case .text(let s), .quoted(let s):
            if s.hasPrefix("https://") || s.hasPrefix("http://"), !s.contains(" ") { return .url(s) }
            if let ref = link(s) { return .pages([ref]) }
            return .text(s)
        }
    }
}
