import CoreGraphics
import Testing
@testable import BitTextKit

/// The iPhone's tap targets on components, probed by point (B-13): a checkbox takes taps over
/// 44x44 pt centred on its box, never past where the text starts; table rows stay 32 pt but
/// take taps over 44 pt, the nearest row winning.
@Suite struct TapTargetTests {
    let size: CGFloat = 17

    /// A task line's marker slot (`- [ ] `) on a line at `y`, as `firstRect(for:)` gives it.
    func slot(y: CGFloat) -> CGRect {
        CGRect(x: 20, y: y, width: EditorMetrics.listIndent(size: size), height: 22)
    }

    @Test func checkboxTakesA44PointSquareUpToTheText() {
        let s = slot(y: 100)
        let box = EditorMetrics.taskBox(x: s.minX, centerY: s.midY, size: size)
        let tap = EditorMetrics.taskTapRect(slot: s, size: size)
        #expect(tap.height == 44)
        #expect(abs(tap.midY - box.midY) < 0.01)
        #expect(tap.maxX == s.maxX)                                   // clipped at the text start
        #expect(abs((box.midX - tap.minX) - 22) < 0.01)               // 22 pt left of the box's middle
        let hits = [CGPoint(x: box.midX, y: box.midY - 21.5), CGPoint(x: box.midX, y: box.midY + 21.5),
                    CGPoint(x: box.midX - 21.5, y: box.midY), CGPoint(x: s.maxX - 0.5, y: box.midY),
                    CGPoint(x: box.minX - 10, y: box.maxY + 12)]
        for p in hits { #expect(tap.contains(p), "\(p) misses the checkbox") }
        let misses = [CGPoint(x: box.midX, y: box.midY - 22.5), CGPoint(x: box.midX, y: box.midY + 22.5),
                      CGPoint(x: s.maxX + 0.5, y: box.midY), CGPoint(x: box.midX - 22.5, y: box.midY)]
        for p in misses { #expect(!tap.contains(p), "\(p) hits the checkbox") }
    }

    /// Two tasks on lines next to each other: their targets overlap; the nearer box wins.
    @Test func adjacentCheckboxesNearestWins() throws {
        let a = EditorMetrics.taskTapRect(slot: slot(y: 100), size: size)
        let b = EditorMetrics.taskTapRect(slot: slot(y: 126), size: size)
        #expect(a.intersects(b))
        let x = a.midX
        #expect(EditorMetrics.nearestTap([a, b], at: CGPoint(x: x, y: a.midY - 20)) == 0)
        #expect(EditorMetrics.nearestTap([a, b], at: CGPoint(x: x, y: a.midY + 12)) == 0)
        #expect(EditorMetrics.nearestTap([a, b], at: CGPoint(x: x, y: b.midY - 12)) == 1)
        #expect(EditorMetrics.nearestTap([a, b], at: CGPoint(x: x, y: b.midY + 20)) == 1)
        #expect(EditorMetrics.nearestTap([a, b], at: CGPoint(x: x, y: b.midY + 23)) == nil)
        #expect(EditorMetrics.nearestTap([a, b], at: CGPoint(x: a.maxX + 1, y: a.midY)) == nil)
    }

    /// A header and two rows, 32 pt each: every point inside picks the row under it, and the
    /// first and last rows reach 6 pt past the table (to 44 pt), no further.
    @Test func tableRowsTake44PointTaps() {
        let theme = EditorTheme.iPhone
        let h = theme.tableRowHeight
        #expect(h < 44)
        let reach = (44 - h) / 2
        func row(_ y: CGFloat) -> Int? { EditorMetrics.tableTapRow(y: y, rowHeight: h, rows: 3) }
        #expect(row(-reach) == 0)
        #expect(row(-reach - 0.5) == nil)
        #expect(row(h - 0.5) == 0)
        #expect(row(h + 0.5) == 1)
        #expect(row(2 * h - 0.5) == 1)
        #expect(row(2 * h + 0.5) == 2)
        #expect(row(3 * h + reach - 0.5) == 2)
        #expect(row(3 * h + reach + 0.5) == nil)
        // The rows reach out only into the table's own margins.
        #expect(reach <= theme.tableMargin)
    }
}
