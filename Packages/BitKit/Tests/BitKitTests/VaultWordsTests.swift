import Foundation
import Testing
@testable import BitKit

/// The vault's own words for spelling (3.13): 3 or more uses across 2 or more pages, prose
/// only, Latin script only; counted again only for the pages that changed.
@Suite struct VaultWordsTests {

    @Test func wordsAreProseOnly() {
        let w = VaultWords.words(in: """
            # Gangneung trip
            Met Minjun in Gangneung. `kubectl` in code, $\\alpha$ in math, https://example.com/Zyx and
            a@b.com, #tagword, @2026-12-01 and p0x2 and naïve café. 강릉에서 만났다.
            ```
            Gangneung in a fence
            ```
            """)
        #expect(w["Gangneung"] == 2)
        #expect(w["Minjun"] == 1)
        #expect(w["naïve"] == 1 && w["café"] == 1)
        #expect(w["kubectl"] == nil && w["alpha"] == nil && w["Zyx"] == nil && w["example"] == nil)
        #expect(w["tagword"] == nil && w["com"] == nil && w["p0x2"] == nil)
        #expect(w["in"] == nil)                 // under 3 letters
        #expect(!w.keys.contains { $0.unicodeScalars.contains { $0.value >= 0xAC00 && $0.value <= 0xD7A3 } })
    }

    @Test func threeUsesAcrossTwoPages() {
        let words = VaultWords.frequent(in: [
            "# A\nMinjun and Minjun and Minjun went to Sokcho with Jisoo.",
            "# B\nJisoo, jisoo. Gangneung.",
            "# C\nGangneung, Gangneung",
            "# D\nJisoo",
        ])
        #expect(!words.contains("Minjun"))      // three uses on one page
        #expect(!words.contains("Sokcho"))      // once
        #expect(words.contains("Jisoo") && words.contains("jisoo"))   // case-insensitive count, both spellings
        #expect(words.contains("Gangneung"))
    }

    @Test func refreshReadsOnlyChangedPages() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        let store = try Store(url: dir.appendingPathComponent("bit.sqlite"))
        let vault = VaultWords(store: store)
        let a = try await store.createPage(body: "# A\nKyoto and Kyoto")
        _ = try await store.createPage(body: "# B\nnothing here")
        #expect(await vault.refresh().isEmpty)
        let b = try await store.createPage(body: "# C\nKyoto again")
        #expect(await vault.refresh().contains("Kyoto"))
        _ = try await store.updateBody(a.id, body: "# A\nOsaka")
        #expect(await !vault.refresh().contains("Kyoto"))
        _ = try await store.updateBody(a.id, body: "# A\nKyoto Kyoto Kyoto")
        try await store.trash(b.id)
        #expect(await !vault.refresh().contains("Kyoto"))   // one page left
    }
}
