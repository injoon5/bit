#if os(macOS)
import AppKit
import Testing
@testable import BitTextKit
import BitKit

/// B-14: a table cell styles every inline kind the way the text does, with the markers hidden.
@MainActor
@Suite struct TableCellTextTests {
    @Test func cellsStyleEveryInlineKind() throws {
        let raw = "**b** *i* `c` ~~gone~~ ==hi== [site](https://example.com) $x^2$ #tag @2026-12-01 [[Page|p:1]]"
        let cell = TableCellText.attributed(raw, theme: .mac, header: false, align: .none)
        let s = cell.string as NSString
        for marker in ["**", "~~", "==", "](", "$", "[[", "|p:"] { #expect(!cell.string.contains(marker), "\(marker) shows in \(cell.string)") }
        func attrs(_ text: String) throws -> [NSAttributedString.Key: Any] {
            let r = s.range(of: text)
            try #require(r.location != NSNotFound, "\(text) missing from \(cell.string)")
            return cell.attributes(at: r.location, effectiveRange: nil)
        }
        func font(_ text: String) throws -> NSFont { try #require(try attrs(text)[.font] as? NSFont) }
        #expect(try font("b").fontDescriptor.symbolicTraits.contains(.bold))
        #expect(try font("i").fontDescriptor.symbolicTraits.contains(.italic))
        #expect(try font("c").fontDescriptor.symbolicTraits.contains(.monoSpace))
        #expect(try attrs("gone")[.strikethroughStyle] as? Int == NSUnderlineStyle.single.rawValue)
        #expect(try attrs("hi")[.backgroundColor] != nil)
        #expect(try attrs("site")[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue)
        #expect(try attrs("site")[.foregroundColor] as? NSColor == PlatformColor.bitAccent)
        #expect(try font("x^2").fontDescriptor.symbolicTraits.contains(.monoSpace))
        #expect(try attrs("tag")[.foregroundColor] as? NSColor == PlatformColor.bitAccent)
        #expect(try attrs("Page")[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue)
        // A click in a cell edits it: nothing in it is a link.
        cell.enumerateAttribute(.link, in: NSRange(location: 0, length: cell.length)) { v, _, _ in #expect(v == nil) }
    }

    /// Q-03: a table cell edit on iPhone goes through UIKit's `replace`, which (while the text
    /// isn't first responder) also turned the `---` rule above the table into an em dash. The
    /// repair put the table back two characters late, so the header gained `| ` and an empty
    /// first column. The repair now compares whole texts.
    @Test func blockReplaceRepairsTextBesideTheRange() throws {
        let before = "# T\nIntro\n---\n| a | b |\n| --- | --- |\n| 1 | 2 |"
        let table = (before as NSString).range(of: "| a | b |\n| --- | --- |\n| 1 | 2 |")
        let meant = "| a | b |\n| --- | --- |\n| Q | 2 |"
        // What UIKit left: the rule and the delimiter row as em dashes.
        let landed = "# T\nIntro\n—\n| a | b |\n| — | — |\n| Q | 2 |"
        let fix = try #require(landed.repair(replacing: table, of: before, with: meant))
        let repaired = (landed as NSString).replacingCharacters(in: NSRange(location: fix.range.lowerBound, length: fix.range.count), with: fix.replacement)
        #expect(repaired == "# T\nIntro\n---\n| a | b |\n| --- | --- |\n| Q | 2 |")
        // Landed as given: nothing to repair.
        #expect((before as NSString).replacingCharacters(in: table, with: meant).repair(replacing: table, of: before, with: meant) == nil)
    }
}
#endif
