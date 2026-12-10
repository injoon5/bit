import Foundation

/// Fuzzy matching for `[[` completion and quick open. Subsequence matching
/// with bonuses for prefixes, word starts and runs, plus Korean 초성 matching:
/// `ㄷㅋ` finds 도쿄, and a partly typed syllable (`도` while typing 도쿄) matches.
public enum FuzzyMatch {

    /// A score (higher is better), or `nil` when `query` doesn't match `candidate`.
    public static func score(_ query: String, _ candidate: String) -> Int? {
        let q = Array(query.lowercased().unicodeScalars).filter { !$0.properties.isWhitespace }
        guard !q.isEmpty else { return 0 }
        let c = Array(candidate.lowercased().unicodeScalars)
        var score = 0
        var ci = 0
        var lastMatch = -2
        var firstMatch = -1
        for (qi, qc) in q.enumerated() {
            var found = false
            while ci < c.count {
                if matches(qc, c[ci], isLast: qi == q.count - 1) {
                    if firstMatch < 0 { firstMatch = ci }
                    score += 1
                    if ci == lastMatch + 1 { score += 5 }
                    if ci == 0 { score += 8 }
                    else if !isWordChar(c[ci - 1]) { score += 6 }
                    lastMatch = ci
                    ci += 1
                    found = true
                    break
                }
                ci += 1
            }
            if !found { return nil }
        }
        score -= min(20, c.count / 4)
        score -= min(10, max(0, firstMatch))
        if candidate.lowercased().hasPrefix(query.lowercased()) { score += 20 }
        return score
    }

    /// The characters of `candidate` that `score` matched, as UTF-16 ranges (runs merged),
    /// for drawing them emphasized in a row. Nil when it doesn't match.
    public static func matchedRanges(_ query: String, _ candidate: String) -> [Range<Int>]? {
        let q = Array(query.lowercased().unicodeScalars).filter { !$0.properties.isWhitespace }
        guard !q.isEmpty else { return [] }
        var ranges: [Range<Int>] = []
        var qi = 0
        var offset = 0
        for scalar in candidate.unicodeScalars {
            let width = scalar.utf16.count
            defer { offset += width }
            guard qi < q.count else { break }
            let lower = String(scalar).lowercased().unicodeScalars.first ?? scalar
            guard matches(q[qi], lower, isLast: qi == q.count - 1) else { continue }
            if let last = ranges.last, last.upperBound == offset {
                ranges[ranges.count - 1] = last.lowerBound..<(offset + width)
            } else {
                ranges.append(offset..<(offset + width))
            }
            qi += 1
        }
        return qi == q.count ? ranges : nil
    }

    private static func isWordChar(_ s: Unicode.Scalar) -> Bool {
        s.properties.isAlphabetic || s.properties.numericType != nil
    }

    private static func matches(_ q: Unicode.Scalar, _ c: Unicode.Scalar, isLast: Bool) -> Bool {
        if q == c { return true }
        guard let initial = Hangul.choseong(of: c), let cCoda = Hangul.coda(c.value) else { return false }
        // 초성: a compatibility jamo matches a syllable with that initial.
        if Hangul.initials.contains(q) { return initial == q }
        // A syllable still being composed (no final consonant yet) matches a
        // syllable that starts with it: `도` ~ `독`, and `도` at the end ~ `도`.
        if isLast, Hangul.coda(q.value) == 0 { return c.value - UInt32(cCoda) == q.value }
        return false
    }
}
