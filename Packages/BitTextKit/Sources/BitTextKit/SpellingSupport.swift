import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Each paragraph's spelling language (3.14, `SpellingLanguage`): detected off the main
/// thread a moment after it is asked for, then cached by the paragraph's text. Until then (and
/// for Korean, short or usual-language text) the checker's own language applies. Editors hear
/// of new results through `detected` and check those paragraphs again.
@MainActor
final class ParagraphLanguages {
    static let shared = ParagraphLanguages()
    static let detected = Notification.Name("bit.paragraphLanguagesDetected")

    let available: [String]
    let preferred: [String]
    /// The checker's language for Latin words when a paragraph has none of its own.
    let defaultLanguage: String
    /// By paragraph text: its language, or "" for the default.
    private var cache = BoundedCache<String, String>(limit: 3000)
    private var pending = Set<String>()
    private var timer: Timer?

    init() {
        #if os(macOS)
        available = NSSpellChecker.shared.availableLanguages
        #else
        available = UITextChecker.availableLanguages
        #endif
        preferred = Locale.preferredLanguages
        defaultLanguage = SpellingLanguage.defaultLanguage(available: available, preferred: preferred)
    }

    /// The language to check `paragraph` in, if not the default. Unknown ones are detected in
    /// the background (posting `detected` when one turns out not to be the default).
    func language(for paragraph: String) -> String? {
        guard SpellingLanguage.isCandidate(paragraph) else { return nil }
        if let known = cache.get(paragraph) { return known.isEmpty ? nil : known }
        // Debounced: a paragraph being typed is detected once typing pauses.
        if pending.insert(paragraph).inserted { schedule() }
        return nil
    }

    /// Checks: the language, detected now.
    func detectNow(_ paragraph: String) -> String? {
        let found = SpellingLanguage.detect(paragraph, available: available, preferred: preferred, defaultLanguage: defaultLanguage)
        cache.set(paragraph, found ?? "")
        return found
    }

    private func schedule() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.run() }
        }
        RunLoop.main.add(t, forMode: .default)
        timer = t
    }

    private func run() {
        timer = nil
        let batch = Array(pending.prefix(400))
        pending.subtract(batch)
        if !pending.isEmpty { schedule() }
        guard !batch.isEmpty else { return }
        let (available, preferred, fallback) = (available, preferred, defaultLanguage)
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                batch.map { ($0, SpellingLanguage.detect($0, available: available, preferred: preferred, defaultLanguage: fallback) ?? "") }
            }.value
            guard let self else { return }
            for (text, language) in found { cache.set(text, language) }
            let other = found.filter { !$0.1.isEmpty }.map(\.0)
            if !other.isEmpty { NotificationCenter.default.post(name: Self.detected, object: nil, userInfo: ["texts": other]) }
        }
    }
}

extension BitTextView {
    /// The vault's own words (3.13, `VaultWords`), set by the app: no editor marks them.
    /// A per-document ignore list on the Mac and the iPhone's own marks; never the user's
    /// dictionary.
    public static var vaultWords: Set<String> {
        get { VaultSpelling.words }
        set {
            guard newValue != VaultSpelling.words else { return }
            VaultSpelling.words = newValue
            VaultSpelling.lower = Set(newValue.map { $0.lowercased() })
            NotificationCenter.default.post(name: VaultSpelling.changed, object: nil)
        }
    }

    static func isVaultWord(_ word: String) -> Bool {
        VaultSpelling.words.contains(word) || VaultSpelling.lower.contains(word.lowercased())
    }

    /// The lines of the text whose text is one of `texts` (paragraph languages just detected).
    func lineIndices(withText texts: Set<String>) -> [Int] {
        let doc = engine.document
        let text = engine.storage.string as NSString
        let lengths = Set(texts.map { ($0 as NSString).length })
        return doc.lines.indices.filter { i in
            let l = doc.lines[i]
            return lengths.contains(l.length) && texts.contains(text.substring(with: NSRange(location: l.start, length: l.length)))
        }
    }
}

@MainActor
enum VaultSpelling {
    static var words = Set<String>()
    static var lower = Set<String>()
    static let changed = Notification.Name("bit.vaultWordsChanged")
}
