import Foundation

/// Which of the system spell checker's marks bit keeps. The system checker doesn't know
/// Korean particles and endings (it flags correct words such as 카카오톡으로, 정리하고) or
/// romanized names written among Korean (Minjun, Gangneung); bit's own KoreanCheck covers
/// Korean, so the system's marks on those are dropped.
public enum SpellingFilter {
    /// Whether to keep a system spelling mark on `word`, found in the paragraph `line`.
    public static func keepsSystemMark(_ word: some StringProtocol, inLine line: some StringProtocol) -> Bool {
        if word.unicodeScalars.contains(where: isHangul) { return false }
        if let first = word.unicodeScalars.first, first.properties.isUppercase,
           line.unicodeScalars.contains(where: isHangul) { return false }
        return true
    }

    /// Hangul syllables and jamo (compatibility jamo included).
    static func isHangul(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xD7B0...0xD7FF: true
        default: false
        }
    }
}
