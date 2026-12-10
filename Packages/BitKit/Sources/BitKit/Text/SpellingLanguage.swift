import Foundation
import NaturalLanguage

/// Which language a paragraph is spell-checked in (3.14): its own, when NaturalLanguage is
/// sure it is another Latin-script language than the person's usual one (a German paragraph in
/// English notes is checked as German). After Runestone's ParagraphSpellingLanguageService.
/// Korean stays KoreanCheck's: a paragraph with Hangul in it is never given a language here.
public enum SpellingLanguage {
    /// Fewer letters than this: too little to tell.
    public static let minLetters = 20
    /// How sure NaturalLanguage must be.
    public static let minConfidence = 0.75

    /// The checker's language for Latin words when nothing says otherwise: the first preferred
    /// language the checker has, other than Korean, else English. `available` are the checker's
    /// codes (`en_US`, `de`), `preferred` the system's (`en-GB`, `ko-KR`).
    public static func defaultLanguage(available: [String], preferred: [String]) -> String {
        let have = Set(available)
        let wanted = preferred.map { $0.replacingOccurrences(of: "-", with: "_") }
        return wanted.first { !$0.hasPrefix("ko") && have.contains($0) }
            ?? wanted.lazy.map { String($0.prefix(2)) }.first { $0 != "ko" && have.contains($0) }
            ?? wanted.lazy.compactMap { w in available.first { $0.hasPrefix(String(w.prefix(2))) && !w.hasPrefix("ko") } }.first
            ?? (have.contains("en_US") ? "en_US" : "en")
    }

    /// Whether `paragraph` is worth detecting at all: enough Latin letters, no Hangul.
    public static func isCandidate(_ paragraph: String) -> Bool {
        var letters = 0
        for s in paragraph.unicodeScalars {
            if SpellingFilter.isHangul(s) { return false }
            if s.properties.isAlphabetic, s.value < 0x250 { letters += 1 }
        }
        return letters >= minLetters
    }

    /// The checker language for `paragraph` when it differs from `defaultLanguage`; nil to keep
    /// the default (unsure, too short, Korean, or the same language).
    public static func detect(_ paragraph: String, available: [String], preferred: [String], defaultLanguage: String) -> String? {
        guard isCandidate(paragraph) else { return nil }
        let recognizer = NLLanguageRecognizer()
        let bases = Set(available.map { String($0.prefix(2)) })
        recognizer.languageConstraints = latin.filter { bases.contains($0.rawValue) }
        recognizer.processString(paragraph)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= minConfidence else { return nil }
        let base = language.rawValue
        guard base != String(defaultLanguage.prefix(2)) else { return nil }
        return checkerCode(base, available: available, preferred: preferred)
    }

    /// The checker's code for a language: the person's regional one when the checker has it
    /// (`de_CH` for a Swiss German speaker), else the plain one, else the first regional one.
    static func checkerCode(_ base: String, available: [String], preferred: [String]) -> String? {
        let regional = preferred.map { $0.replacingOccurrences(of: "-", with: "_") }.first { $0.hasPrefix(base + "_") && available.contains($0) }
        return regional ?? (available.contains(base) ? base : available.first { $0.hasPrefix(base + "_") })
    }

    /// Latin-script languages the system checkers usually have.
    static let latin: [NLLanguage] = [.english, .german, .french, .spanish, .italian, .portuguese, .dutch, .swedish,
                                      .danish, .norwegian, .finnish, .polish, .turkish, .czech, .hungarian, .romanian,
                                      .vietnamese, .indonesian, .catalan, .croatian, .slovak]
}
