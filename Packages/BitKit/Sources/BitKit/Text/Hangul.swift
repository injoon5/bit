import Foundation

/// Hangul in Unicode. A precomposed syllable (가…힣) encodes its initial
/// (초성, 19), vowel (21) and final (종성, 28 with none) as
/// `0xAC00 + (initial × 21 + vowel) × 28 + final`.
enum Hangul {
    static let syllables: ClosedRange<UInt32> = 0xAC00...0xD7A3
    /// Conjoining jamo (decomposed text, old Hangul).
    static let jamo: ClosedRange<UInt32> = 0x1100...0x11FF
    /// Compatibility jamo: letters typed on their own (ㄱ, ㅏ).
    static let compatibilityJamo: ClosedRange<UInt32> = 0x3131...0x318E
    /// The consonants among them (ㄱ…ㅎ, clusters like ㄳ included).
    static let compatibilityConsonants: ClosedRange<UInt32> = 0x3131...0x314E
    /// The 19 initials in syllable order, as compatibility jamo.
    static let initials: [Unicode.Scalar] = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".unicodeScalars)

    @inline(__always) static func isSyllable(_ c: UInt16) -> Bool { c >= 0xAC00 && c <= 0xD7A3 }

    /// A syllable's initial as compatibility jamo (도 → ㄷ); nil for anything else.
    static func choseong(of s: Unicode.Scalar) -> Unicode.Scalar? {
        guard syllables.contains(s.value) else { return nil }
        return initials[Int(s.value - 0xAC00) / 588]
    }

    /// A syllable's final consonant (종성) index, 0 when it has none (4 = ㄴ, 8 = ㄹ); nil for anything else.
    static func coda(_ v: UInt32) -> Int? { syllables.contains(v) ? Int(v - 0xAC00) % 28 : nil }
    static func coda(_ c: UInt16) -> Int? { coda(UInt32(c)) }
}
