#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

@MainActor
@Suite struct SpellingTests {
    /// The spelling cache drops its least recently used lines, never every line at once (A1-17),
    /// and Learn / Ignore forget only the lines with that word.
    @Test func spellingCacheDropsOneLineAtATime() {
        var c = BoundedCache<String, Int>(limit: 3)
        for (i, s) in ["a teh", "b", "c teh"].enumerated() { c.set(s, i) }
        c.set("d", 3)
        #expect(c.count == 3 && c.get("a teh") == nil && c.get("b") == 1)
        c.removeAll { $0.contains("teh") }
        #expect(c.count == 2 && c.get("b") == 1 && c.get("d") == 3)
    }

    /// 3.13: the vault's words go in the view's own ignore list (never the user's dictionary),
    /// and a system mark on one is dropped.
    @Test func vaultWordsAreIgnoredPerDocument() {
        let e = HeadlessEditor("# T\nWe met Zyxquorian at the station.")
        let checker = NSSpellChecker.shared
        let tag = e.text.spellCheckerDocumentTag
        BitTextView.vaultWords = ["Zyxquorian"]
        defer { BitTextView.vaultWords = [] }
        #expect(checker.ignoredWords(inSpellDocumentWithTag: tag)?.contains("Zyxquorian") == true)
        #expect(!checker.hasLearnedWord("Zyxquorian"))
        let r = (e.string as NSString).range(of: "Zyxquorian")
        let kept = e.text.textView(e.text, didCheckTextIn: NSRange(location: 0, length: (e.string as NSString).length),
                                   types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: [:],
                                   results: [NSTextCheckingResult.spellCheckingResult(range: r)],
                                   orthography: NSOrthography.defaultOrthography(forLanguage: "en"), wordCount: 6)
        #expect(kept.isEmpty)
        BitTextView.vaultWords = []
        #expect(checker.ignoredWords(inSpellDocumentWithTag: tag)?.contains("Zyxquorian") != true)
    }

    /// 3.14: a German paragraph in English notes is checked as German, once its language is known.
    @Test func paragraphLanguageGoesToTheChecker() {
        let german = "Ich habe heute leider keine Zeit, weil ich noch arbeiten muss und morgen sehr früh aufstehe."
        let e = HeadlessEditor("# T\nAn English line with enough words in it to tell.\n\(german)")
        let languages = ParagraphLanguages.shared
        guard languages.available.contains(where: { $0.hasPrefix("de") }), !languages.defaultLanguage.hasPrefix("de") else { return }
        #expect(languages.detectNow(german)?.hasPrefix("de") == true)
        let line = (e.string as NSString).range(of: german)
        #expect(e.text.spellingLanguage(in: line)?.hasPrefix("de") == true)
        var types = NSTextCheckingResult.CheckingType.spelling.rawValue | NSTextCheckingResult.CheckingType.orthography.rawValue
        let options = e.text.textView(e.text, willCheckTextIn: line, options: [:], types: &types)
        #expect((options[.orthography] as? NSOrthography)?.dominantLanguage.hasPrefix("de") == true)
        #expect(types & NSTextCheckingResult.CheckingType.orthography.rawValue == 0)
        // Across the English line too: the system's own choice.
        #expect(e.text.spellingLanguage(in: NSRange(location: 4, length: NSMaxRange(line) - 4)) == nil)
        // The checker takes the language from the orthography: German words aren't misspelled in German.
        let marks = NSSpellChecker.shared.check(german, range: NSRange(location: 0, length: (german as NSString).length),
                                                types: NSTextCheckingResult.CheckingType.spelling.rawValue,
                                                options: [.orthography: NSOrthography.defaultOrthography(forLanguage: "de")],
                                                inSpellDocumentWithTag: 0, orthography: nil, wordCount: nil)
        #expect(marks.isEmpty)
    }
}
#endif
