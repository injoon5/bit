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
                    if ci == lastMatch + 1 { score += 5 }               // a run
                    if ci == 0 { score += 8 }                              // prefix
                    else if !isWordChar(c[ci - 1]) { score += 6 }          // word start
                    lastMatch = ci
                    ci += 1
                    found = true
                    break
                }
                ci += 1
            }
            if !found { return nil }
        }
        // Prefer short candidates and early matches.
        score -= min(20, c.count / 4)
        score -= min(10, max(0, firstMatch))
        if candidate.lowercased().hasPrefix(query.lowercased()) { score += 20 }
        return score
    }

    private static func isWordChar(_ s: Unicode.Scalar) -> Bool {
        s.properties.isAlphabetic || s.properties.numericType != nil
    }

    private static let choseong: [UInt32] = [
        0x3131, 0x3132, 0x3134, 0x3137, 0x3138, 0x3139, 0x3141, 0x3142, 0x3143, 0x3145,
        0x3146, 0x3147, 0x3148, 0x3149, 0x314A, 0x314B, 0x314C, 0x314D, 0x314E,
    ]

    private static func matches(_ q: Unicode.Scalar, _ c: Unicode.Scalar, isLast: Bool) -> Bool {
        if q == c { return true }
        guard (0xAC00...0xD7A3).contains(c.value) else { return false }
        let ci = c.value - 0xAC00
        // 초성: a compatibility jamo matches a syllable with that initial.
        if let idx = choseong.firstIndex(of: q.value) { return ci / 588 == UInt32(idx) }
        // A syllable still being composed (no final consonant yet) matches a
        // syllable that starts with it: `도` ~ `독`, and `도` at the end ~ `도`.
        if isLast, (0xAC00...0xD7A3).contains(q.value) {
            let qi = q.value - 0xAC00
            return qi % 28 == 0 && qi / 28 == ci / 28
        }
        return false
    }
}
