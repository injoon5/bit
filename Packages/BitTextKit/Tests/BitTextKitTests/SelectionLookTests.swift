#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// The selected look (SPEC S10): a component in a selection tints itself; the system's slab
/// over its line goes and a handle beside it is one line high. The iPhone's
/// `selectionRects(for:)` hands the system's rectangles to `selectionLook`; here the same
/// function runs on the rectangles the system gives for these lines.
@MainActor
@Suite struct SelectionLookTests {
    private static let table = "| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |"

    /// The system's rectangles for `range`: one slab per line, as wide as the text.
    private func system(_ e: HeadlessEditor, _ range: Range<Int>) -> [SelectionLook.Rect] {
        let doc = e.text.document
        let lines = doc.lineIndex(containing: range.lowerBound)...doc.lineIndex(containing: range.upperBound)
        var out: [SelectionLook.Rect] = []
        for i in lines {
            guard let frame = e.text.lineFrame(at: doc.lines[i].start), frame.height > 0.5 else { continue }
            out.append(SelectionLook.Rect(rect: CGRect(x: e.text.textOrigin.x, y: frame.minY + e.text.textOrigin.y, width: e.text.columnWidth, height: frame.height)))
        }
        if !out.isEmpty {
            out[0].containsStart = true
            out[out.count - 1].containsEnd = true
        }
        return out
    }

    /// P-09: a selection that ends on a table or a formula has an end handle one line high,
    /// not one as tall as the component, and no slab over the component (P-08).
    @Test func handleStemIsOneLine() throws {
        let e = HeadlessEditor("# T\nabove\n\(Self.table)\nmiddle\n$$\nx^2 + y^2\n$$\nafter")
        e.text.layoutOverlays()
        e.layout()
        let line = ceil(e.text.theme.bodySize * e.text.theme.bodyLineHeight)
        let tableEnd = e.end(Self.table), mathStart = e.at("$$"), mathEnd = e.at("$$\nafter", 2)
        let rules = e.text.engine.selectionRules
        let tableFrame = try #require(rules.leaf(at: tableEnd).flatMap { e.text.unitFrame($0) })
        let mathFrame = try #require(rules.leaf(at: mathStart).flatMap { e.text.unitFrame($0) })
        #expect(tableFrame.drawn.height > line * 2)

        // From "above" to the table's end.
        var range = e.at("above")..<tableEnd
        var before = system(e, range)
        var after = e.text.selectionLook(before, for: range)
        #expect(before.contains { $0.containsEnd && $0.rect.height > line * 2 })
        let end = try #require(after.first { $0.containsEnd })
        #expect(end.rect.height <= line && end.rect.maxY == tableFrame.drawn.maxY && end.rect.maxX == tableFrame.drawn.maxX)
        #expect(!after.contains { $0.rect.width > 1 && $0.rect.midY > tableFrame.lines.minY && $0.rect.midY < tableFrame.lines.maxY })
        // The text line above keeps its rectangle and the start.
        #expect(after.first == before.first)

        // The formula alone (a unit): a stem at each corner, nothing over it.
        range = mathStart..<mathEnd
        before = system(e, range)
        after = e.text.selectionLook(before, for: range)
        #expect(after.count == 2)
        #expect(after.first?.containsStart == true && after.first?.rect.minY == mathFrame.drawn.minY && after.first?.rect.minX == mathFrame.drawn.minX)
        #expect(after.last?.containsEnd == true && after.last?.rect.maxY == mathFrame.drawn.maxY)
        #expect(after.allSatisfy { $0.rect.width == 0 && $0.rect.height <= line })

        // Through both: text lines keep their rectangles, neither component has one.
        range = e.at("above")..<e.end("after")
        before = system(e, range)
        after = e.text.selectionLook(before, for: range)
        #expect(after.first?.containsStart == true && after.last?.containsEnd == true)
        #expect(after.count == 3)

        // Ending at the start of the formula's line (the line break before it taken): the end
        // handle is one line high at the formula's corner, not as tall as the formula.
        range = e.at("middle")..<mathStart
        before = system(e, range)
        #expect(before.last?.containsEnd == true && (before.last?.rect.height ?? 0) > line)
        after = e.text.selectionLook(before, for: range)
        #expect(after.last?.containsEnd == true && after.last?.rect.minY == mathFrame.drawn.minY)
        #expect((after.last?.rect.height ?? 99) <= line)
        #expect(after.first == before.first)

        // A selection with no component in it is untouched.
        range = e.at("above")..<e.end("above")
        before = system(e, range)
        #expect(e.text.selectionLook(before, for: range) == before)
    }
}
#endif
