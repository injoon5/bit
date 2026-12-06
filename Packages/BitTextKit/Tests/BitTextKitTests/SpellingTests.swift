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
}
#endif
