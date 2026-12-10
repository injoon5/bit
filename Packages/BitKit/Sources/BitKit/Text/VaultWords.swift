import Foundation
import GRDB

/// The vault's own words (3.13): Latin-script words written 3 or more times across 2 or more
/// pages (names, places, jargon), which the spell checker then leaves alone in every page
/// (a per-document ignore list, never the user's global dictionary). Derived from the page
/// bodies, held in memory only and never synced. Counted off the main thread; a refresh
/// reads only the pages that changed since the last one.
public actor VaultWords {
    /// Seen this many times in all…
    public static let minCount = 3
    /// …across this many pages.
    public static let minPages = 2
    /// The most frequent this many make the list.
    public static let limit = 5000

    private let store: Store
    /// Each page's counts, and when it changed.
    private var pages: [String: (updatedAt: Date, counts: [String: Int])] = [:]
    /// By the word in lower case: its uses, its pages, and how it is spelled (up to 3 forms).
    private var totals: [String: Total] = [:]

    struct Total {
        var count = 0
        var pages = 0
        var forms: [String: Int] = [:]
    }

    public init(store: Store) { self.store = store }

    /// The words, as they are written, after reading the pages that changed.
    public func refresh() -> Set<String> {
        let rows: [(String, Date)] = (try? store.pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, updatedAt FROM page WHERE trashedAt IS NULL AND kind NOT IN ('template', 'search')
                """).map { ($0["id"] as String, $0["updatedAt"] as Date) }
        }) ?? []
        var live = Set<String>()
        var changed: [String] = []
        for (id, updated) in rows {
            live.insert(id)
            if pages[id]?.updatedAt != updated { changed.append(id) }
        }
        for id in pages.keys where !live.contains(id) { remove(id) }
        let updated = Dictionary(rows, uniquingKeysWith: { a, _ in a })
        for chunk in stride(from: 0, to: changed.count, by: 200).map({ Array(changed[$0..<min($0 + 200, changed.count)]) }) {
            let bodies: [(String, String)] = (try? store.pool.read { db in
                try Row.fetchAll(db, sql: "SELECT id, body FROM page WHERE id IN (\(chunk.map { _ in "?" }.joined(separator: ",")))",
                                 arguments: StatementArguments(chunk)).map { ($0["id"] as String, $0["body"] as String) }
            }) ?? []
            for (id, body) in bodies {
                remove(id)
                let counts = Self.words(in: body)
                pages[id] = (updated[id] ?? Date(), counts)
                add(counts, sign: 1)
            }
        }
        return Self.frequent(totals)
    }

    private func remove(_ id: String) {
        guard let old = pages.removeValue(forKey: id) else { return }
        add(old.counts, sign: -1)
    }

    private func add(_ counts: [String: Int], sign: Int) {
        var seen = Set<String>()
        for (form, n) in counts {
            let key = form.lowercased()
            var t = totals[key] ?? Total()
            t.count += sign * n
            t.forms[form, default: 0] += sign * n
            if t.forms[form]! <= 0 { t.forms[form] = nil }
            if seen.insert(key).inserted { t.pages += sign }
            totals[key] = t.count > 0 ? t : nil
        }
    }

    static func frequent(_ totals: [String: Total]) -> Set<String> {
        let kept = totals.values.filter { $0.count >= minCount && $0.pages >= minPages }
            .sorted { $0.count > $1.count }.prefix(limit)
        var out = Set<String>()
        for t in kept {
            for (form, _) in t.forms.sorted(by: { $0.value > $1.value }).prefix(3) { out.insert(form) }
        }
        return out
    }

    /// The pure part, for tests: words in `bodies` (one per page) that make the list.
    static func frequent(in bodies: [String]) -> Set<String> {
        var totals: [String: Total] = [:]
        for body in bodies {
            var seen = Set<String>()
            for (form, n) in words(in: body) {
                let key = form.lowercased()
                totals[key, default: Total()].count += n
                totals[key, default: Total()].forms[form, default: 0] += n
                if seen.insert(key).inserted { totals[key, default: Total()].pages += 1 }
            }
        }
        return frequent(totals)
    }

    /// A page's Latin-script words of 3 or more letters, as written, with their counts: prose
    /// only (no code, math, dates, URLs, addresses or tags), and no word with a digit in it.
    /// Korean is KoreanCheck's, so Hangul never counts.
    public static func words(in body: String) -> [String: Int] {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        var out: [String: Int] = [:]
        for line in doc.lines where line.style.block.isProse && line.style.block != .blank {
            var lineUnits = Array(units[line.start..<line.end])
            // What isn't prose becomes spaces.
            let blocked = InlineStyle.notProse.union([.embed, .tag, .url])
            for run in line.style.runs where !run.style.isDisjoint(with: blocked) {
                for i in run.range where i < lineUnits.count { lineUnits[i] = 0x20 }
            }
            for m in line.style.markers where m.kind == .linkTarget {
                for i in m.range where i < lineUnits.count { lineUnits[i] = 0x20 }
            }
            let text = String(decoding: lineUnits, as: UTF16.self)
            for token in text.split(whereSeparator: \.isWhitespace) {
                if token.contains("://") || token.hasPrefix("www.") || token.contains("@") || token.contains("blob:")
                    || token.contains(where: \.isNumber) { continue }
                var word = ""
                func flush() {
                    if word.count >= 3 { out[word, default: 0] += 1 }
                    word = ""
                }
                for c in token {
                    if isLatinLetter(c) { word.append(c) } else { flush() }
                }
                flush()
            }
        }
        return out
    }

    /// A letter of the Latin script (ASCII and the Latin-1 and Extended blocks).
    static func isLatinLetter(_ c: Character) -> Bool {
        guard c.isLetter, let s = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
        return s.value < 0x250
    }
}
