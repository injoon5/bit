import Foundation

// Ranking and matching for completion (`[[`, `#`, `:`, property values): pure
// functions the apps feed with the vault's titles, tags and values.

/// Frequency and recency in one number (Firefox's frecency, simplified): every
/// use adds 1, and what a key has decays by half every 28 days. Only ever a
/// tie-break after the fuzzy score.
public struct Frecency: Codable, Sendable, Equatable {
    public static let halfLife: TimeInterval = 28 * 86_400
    /// How many keys are kept (the weakest go first).
    static let limit = 400

    struct Entry: Codable, Sendable, Equatable {
        var score: Double
        var at: Date
    }
    var entries: [String: Entry] = [:]

    public init() {}

    /// How much a use `age` seconds ago still counts (1 now, ½ after 28 days).
    public static func weight(age: TimeInterval) -> Double { pow(0.5, max(0, age) / halfLife) }

    public mutating func bump(_ key: String, at now: Date = Date()) {
        entries[key] = Entry(score: score(key, at: now) + 1, at: now)
        guard entries.count > Self.limit else { return }
        let weakest = entries.map { ($0.key, $0.value.score * Self.weight(age: now.timeIntervalSince($0.value.at))) }
            .sorted { $0.1 < $1.1 }.prefix(entries.count - Self.limit).map(\.0)
        for k in weakest { entries[k] = nil }
    }

    public func score(_ key: String, at now: Date = Date()) -> Double {
        guard let e = entries[key] else { return 0 }
        return e.score * Self.weight(age: now.timeIntervalSince(e.at))
    }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
    public init(data: Data?) {
        self = data.flatMap { try? JSONDecoder().decode(Frecency.self, from: $0) } ?? Frecency()
    }
}

/// "Meeting notes" and "meeting-notes": a title that is nearly one that exists, for
/// the duplicate guard under "Create page".
public enum NearMatch {
    /// Lowercased letters and digits only (case, spaces and punctuation left out), width-folded.
    public static func key(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }))
    }

    /// Equal ignoring case and punctuation, a small edit away (1 from 4 characters, 2 from 9),
    /// or the same 초성 (3 syllables or more: `ㅎㅇㄹ` ~ 회의록, 회의록 ~ 회의론).
    public static func isNear(_ a: String, _ b: String) -> Bool {
        let x = Array(key(a).unicodeScalars), y = Array(key(b).unicodeScalars)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let n = min(x.count, y.count)
        let allowed = n >= 9 ? 2 : n >= 4 ? 1 : 0
        if allowed > 0, abs(x.count - y.count) <= allowed, distance(x, y, limit: allowed) <= allowed { return true }
        if x.count == y.count, x.count >= 3, let cx = initials(x), let cy = initials(y), cx == cy { return true }
        return false
    }

    /// Each character's 초성 (a typed consonant stands for itself); nil if any isn't Hangul.
    private static func initials(_ s: [Unicode.Scalar]) -> [Unicode.Scalar]? {
        var out: [Unicode.Scalar] = []
        for c in s {
            if let i = Hangul.choseong(of: c) { out.append(i) } else if Hangul.initials.contains(c) { out.append(c) } else { return nil }
        }
        return out
    }

    /// Levenshtein distance, giving up past `limit`.
    static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], limit: Int) -> Int {
        var prev = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(1, b.count) where !b.isEmpty {
                row[j] = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            if row.min()! > limit { return limit + 1 }
            prev = row
        }
        return prev[b.count]
    }
}

/// `[[` ranking: the fuzzy score first (a title typed in full above all), then
/// frecency only to break ties; an alias finds its page when the title doesn't.
public enum LinkRanking {
    public struct Candidate: Sendable {
        public var id: String
        public var title: String
        public var aliases: [String]
        public init(id: String, title: String, aliases: [String] = []) {
            self.id = id
            self.title = title
            self.aliases = aliases
        }
    }

    public struct Hit: Sendable, Equatable {
        public var id: String
        /// What the row shows and the link says: the title, or the alias that matched.
        public var text: String
        public var viaAlias: Bool
        public var score: Int
        public init(id: String, text: String, viaAlias: Bool, score: Int) {
            self.id = id
            self.text = text
            self.viaAlias = viaAlias
            self.score = score
        }
    }

    /// `tieBreak`: frecency plus any boost (the current page's parent and siblings), by id.
    public static func rank(_ query: String, _ candidates: [Candidate], tieBreak: [String: Double] = [:]) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var hits: [Hit] = []
        for c in candidates {
            if let score = FuzzyMatch.score(q, c.title) {
                let exact = c.title.compare(q, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame ? 100 : 0
                hits.append(Hit(id: c.id, text: c.title, viaAlias: false, score: score + exact))
            } else if let (alias, score) = c.aliases.compactMap({ a in FuzzyMatch.score(q, a).map { (a, $0) } }).max(by: { $0.1 < $1.1 }) {
                let exact = alias.compare(q, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame ? 100 : 0
                hits.append(Hit(id: c.id, text: alias, viaAlias: true, score: score + exact))
            }
        }
        return hits.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            let a = tieBreak[$0.id] ?? 0, b = tieBreak[$1.id] ?? 0
            if a != b { return a > b }
            return $0.text.localizedStandardCompare($1.text) == .orderedAscending
        }
    }

    /// The page a new title would nearly duplicate (no page has the title itself): the
    /// best-ranked near match.
    public static func similar(to query: String, in candidates: [Candidate], tieBreak: [String: Double] = [:]) -> Candidate? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !candidates.contains(where: { $0.title.compare(q, options: .caseInsensitive) == .orderedSame }) else { return nil }
        return candidates.filter { NearMatch.isNear(q, $0.title) }.max { (tieBreak[$0.id] ?? 0) < (tieBreak[$1.id] ?? 0) }
    }

    /// The page a selection names: its title or an alias, any case (Link to ‹Title›).
    public static func exact(_ text: String, in candidates: [Candidate]) -> Candidate? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.utf16.count <= 200, !t.contains("\n"), !t.contains("[["), !t.contains("]]") else { return nil }
        func same(_ s: String) -> Bool { s.compare(t, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
        return candidates.first { same($0.title) } ?? candidates.first { $0.aliases.contains(where: same) }
    }
}

/// A tag in use: its spelling (the most used case), on how many pages, and how
/// recently those changed (each page counts ½ after 28 days).
public struct TagUse: Sendable, Hashable {
    public var tag: String
    public var count: Int
    public var frecency: Double
    /// The one page that has it, when only one does.
    public var onlyPage: String?
    public init(tag: String, count: Int, frecency: Double, onlyPage: String? = nil) {
        self.tag = tag
        self.count = count
        self.frecency = frecency
        self.onlyPage = onlyPage
    }
}

public enum TagCompletion {
    /// `#query`'s rows: fuzzy first, frecency (the vault's plus `local`, this device's picks)
    /// to break ties. The tag being typed in `currentPage`, found only there, is left out.
    public static func rank(_ query: String, _ uses: [TagUse], currentPage: String? = nil, local: [String: Double] = [:]) -> [TagUse] {
        let q = query.lowercased()
        let scored: [(TagUse, Int, Double)] = uses.compactMap { u in
            if u.tag.lowercased() == q, u.count <= 1, u.onlyPage == currentPage { return nil }
            guard let s = FuzzyMatch.score(query, u.tag) else { return nil }
            return (u, s + (u.tag.lowercased() == q ? 100 : 0), u.frecency + (local[u.tag.lowercased()] ?? 0))
        }
        return scored.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.2 != $1.2 { return $0.2 > $1.2 }
            return $0.0.tag.lowercased() < $1.0.tag.lowercased()
        }.map(\.0)
    }
}

/// A property's values already in use, as completions for its field.
public enum ValueCompletion {
    /// Values that start with what's typed (any case) first, then ones that contain it;
    /// never the text itself. Nothing typed: none.
    public static func matches(_ typed: String, in values: [String], limit: Int = 8) -> [String] {
        let t = typed.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        let opts: String.CompareOptions = [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]
        let others = values.filter { $0.compare(t, options: opts) != .orderedSame }
        let prefix = others.filter { $0.range(of: t, options: opts.union(.anchored)) != nil }
        let contains = others.filter { !prefix.contains($0) && $0.range(of: t, options: opts) != nil }
        return Array((prefix + contains).prefix(limit))
    }
}

/// `:shortcode:` names (GitHub's and Slack's) for the Mac's `:` completion,
/// from the bundled table (most used first).
public enum EmojiShortcodes {
    public struct Entry: Sendable, Hashable {
        public var name: String
        public var emoji: String
    }

    public static let all: [Entry] = {
        guard let url = Bundle.module.url(forResource: "Emoji", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            guard parts.count == 2, !line.hasPrefix("#") else { return nil }
            return Entry(name: String(parts[0]), emoji: String(parts[1]))
        }
    }()

    /// Names that start with `query` (table order), then names with a word that does
    /// (`:heart` → heart, heart_eyes, …, broken_heart), then any that contain it.
    public static func matches(_ query: String, limit: Int = 10, in table: [Entry] = all) -> [Entry] {
        let q = query.lowercased()
        guard !q.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [Entry] = []
        func take(_ test: (String) -> Bool) {
            for e in table where out.count < limit && test(e.name) && !seen.contains(e.emoji) {
                seen.insert(e.emoji)
                out.append(e)
            }
        }
        take { $0 == q }
        take { $0.hasPrefix(q) }
        take { $0.split(separator: "_").dropFirst().contains { $0.hasPrefix(q) } }
        take { $0.contains(q) }
        return out
    }
}
