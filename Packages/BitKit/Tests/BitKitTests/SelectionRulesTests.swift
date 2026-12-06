import Foundation
import Testing
@testable import BitKit

/// Where a caret may rest and what a range may cover (SPEC S1, S2, S6, S7).
@Suite struct SelectionRulesTests {

    private struct Page {
        let text: NSString
        let rules: SelectionRules
        init(_ s: String) {
            text = s as NSString
            rules = SelectionRules(document: MarkdownDocument(text: text), text: text)
        }
        /// The offset where `needle` starts (plus `plus`).
        func at(_ needle: String, _ plus: Int = 0) -> Int {
            let r = text.range(of: needle)
            precondition(r.location != NSNotFound, "\(needle) not in the page")
            return r.location + plus
        }
        func end(_ needle: String) -> Int { at(needle) + (needle as NSString).length }
        func caret(_ to: Int, from: Int, _ move: SelectionRules.Move = .other) -> Range<Int> {
            rules.normalize(to..<to, previous: from..<from, move: move)
        }
        func sub(_ r: Range<Int>) -> String { text.substring(with: NSRange(location: r.lowerBound, length: r.count)) }
    }

    private static let embed = CollectionEmbed.markdown(collection: "01JD8Y2KABCDEFGHJKMNPQRSTV")

    private let page = Page("""
        # Title
        para one
        ![a.png](blob:x)
        ![b.png](blob:y)
        after image
        $$
        x^2
        $$
        after math
        ---
        after rule
        | a | b |
        | --- | --- |
        | 1 | 2 |
        \(embed)
        last
        """)

    @Test func findsEveryLeaf() {
        #expect(page.rules.leaves.map(\.kind) == [.attachments, .math, .rule, .table, .embed])
        #expect(page.sub(page.rules.leaves[0].range) == "![a.png](blob:x)\n![b.png](blob:y)")
        #expect(page.sub(page.rules.leaves[1].range) == "$$\nx^2\n$$")
        #expect(page.sub(page.rules.leaves[3].range) == "| a | b |\n| --- | --- |\n| 1 | 2 |")
        #expect(page.sub(page.rules.leaves[4].range) == Self.embed)
    }

    /// From anywhere to anywhere: the result is a caret in text or exactly one leaf.
    @Test func caretNeverRestsInsideALeaf() {
        let n = page.text.length
        for from in [0, page.at("para one", 2), n] {
            for to in 0...n {
                let r = page.caret(to, from: from)
                if r.isEmpty {
                    #expect(page.rules.leaf(at: r.lowerBound) == nil, "caret at \(r.lowerBound) from \(from) to \(to)")
                    #expect(r.lowerBound >= page.rules.contentStart(ofLineAt: r.lowerBound))
                } else {
                    #expect(page.rules.unit(r) != nil, "range \(r) from \(from) to \(to)")
                }
            }
        }
    }

    /// One press onto a leaf selects it, the next leaves on the far side (B-06), also when
    /// two blocks touch (B-01: table then embed).
    @Test func oneArrowPressCrossesAComponent() {
        let image = page.rules.leaves[0].range, table = page.rules.leaves[3].range, embed = page.rules.leaves[4].range
        let before = page.end("para one")
        #expect(page.caret(before + 1, from: before, .step) == image)
        #expect(page.rules.normalize(image.upperBound..<image.upperBound, previous: image, move: .step) == page.at("after image")..<page.at("after image"))
        #expect(page.rules.normalize(image.lowerBound..<image.lowerBound, previous: image, move: .step) == before..<before)
        // From below, and landing anywhere in the source (Up and Down do).
        #expect(page.caret(image.upperBound, from: page.at("after image"), .step) == image)
        #expect(page.caret(image.lowerBound + 5, from: page.at("after image", 3), .up) == image)
        // Table, then embed, then text.
        #expect(page.rules.normalize(table.upperBound..<table.upperBound, previous: table, move: .step) == embed)
        #expect(page.rules.normalize(embed.lowerBound..<embed.lowerBound, previous: embed, move: .step) == table)
        #expect(page.rules.normalize(embed.upperBound..<embed.upperBound, previous: embed, move: .step) == page.at("last")..<page.at("last"))
        // A click on a selected leaf keeps it.
        #expect(page.rules.normalize((image.lowerBound + 3)..<(image.lowerBound + 3), previous: image, move: .pointer) == image)
    }

    /// A dragged caret jumps a component at its midline: it never enters and never selects it (P-10).
    @Test func draggedCaretJumpsAComponent() {
        let math = page.at("$$\nx^2")
        #expect(page.caret(math + 1, from: page.at("after image"), .drag) == page.end("after image")..<page.end("after image"))
        #expect(page.caret(math + 7, from: page.at("after image"), .drag) == page.at("after math")..<page.at("after math"))
        // Between two components with no text between them: the far side, or the unit when there is none.
        let table = page.at("| a | b |")
        #expect(page.caret(table + 30, from: 0, .drag) == page.end("after rule")..<page.end("after rule"))
        let only = Page("# T\n---")
        #expect(only.caret(only.at("---", 2), from: 0, .drag) == only.end("# T")..<only.end("# T"))
        let stacked = Page("# T\n---\n---\n---")
        #expect(stacked.caret(9, from: 0, .drag) == 8..<11)
    }

    @Test func leafAtThePageEndStaysSelected() {
        let p = Page("# T\ntext\n---")
        let rule = p.rules.leaves[0].range
        #expect(p.rules.normalize(rule.upperBound..<rule.upperBound, previous: rule, move: .step) == rule)
        #expect(p.rules.normalize(rule.lowerBound..<rule.lowerBound, previous: rule, move: .step) == p.end("text")..<p.end("text"))
    }

    /// A range never ends inside a block, and never leaves text joined to a block's line (B-02).
    @Test func selectionExtendsToWholeBlock() {
        let image = page.rules.leaves[0].range, math = page.rules.leaves[1].range
        let a = page.at("para one", 2)
        #expect(page.rules.normalize(a..<(image.lowerBound + 4), previous: a..<a) == a..<image.upperBound)
        #expect(page.rules.normalize((math.lowerBound + 3)..<page.at("after math", 2), previous: 0..<0) == math.lowerBound..<page.at("after math", 2))
        // Shift-Left from the start of the line after: the block and the newline.
        let after = page.at("after image")
        #expect(page.rules.normalize(image.upperBound..<after, previous: after..<after, move: .step) == image.lowerBound..<after)
        // Shift-Right from the end of the line before.
        let end = page.end("para one")
        #expect(page.rules.normalize(end..<(end + 1), previous: end..<end, move: .step) == end..<image.upperBound)
        // Whole lines before a block are fine as they are.
        let whole = page.at("para one")..<image.lowerBound
        #expect(page.rules.normalize(whole, previous: 0..<0) == whole)
        // Everything.
        #expect(page.rules.normalize(0..<page.text.length, previous: 0..<0) == 0..<page.text.length)
    }

    /// O-02: no caret before or inside a block marker; Left from the content start goes up a line.
    @Test func contentStartIsLeftmostStop() {
        let p = Page("# Title\nplain\n- bullet\n1. one\n- [ ] task\n> quote\n## Head\n  - nested")
        for (line, marker) in [("- bullet", 2), ("1. one", 3), ("- [ ] task", 6), ("> quote", 2), ("## Head", 3), ("  - nested", 4)] {
            let start = p.at(line), cs = start + marker
            for move in [SelectionRules.Move.other, .lineBoundary, .up, .down, .pointer] {
                #expect(p.caret(start, from: cs + 2, move) == cs..<cs, "\(line) \(move)")
            }
            for k in 0..<marker { #expect(p.caret(start + k, from: 0) == cs..<cs) }
            // Right from the end of the line above.
            #expect(p.caret(start, from: start - 1, .step) == cs..<cs)
            // Left from the content start: the end of the line above.
            #expect(p.caret(cs - 1, from: cs, .step) == (start - 1)..<(start - 1))
            #expect(p.caret(cs - 1, from: cs) == (start - 1)..<(start - 1))
            // Home there stays.
            #expect(p.caret(start, from: cs, .lineBoundary) == cs..<cs)
        }
        // The title is the first line: there is nowhere to go.
        #expect(p.caret(1, from: 2, .step) == 2..<2)
        #expect(p.caret(0, from: 5, .lineBoundary) == 2..<2)
    }

    @Test func rangesAroundBlockMarkers() {
        let p = Page("# Title\nplain\n- bullet\n- second")
        let start = p.at("- bullet"), cs = start + 2
        // Shift-Home from inside the item: its text only.
        #expect(p.rules.normalize(start..<(cs + 3), previous: (cs + 3)..<(cs + 3), move: .lineBoundary) == cs..<(cs + 3))
        // The whole line takes its marker.
        #expect(p.rules.normalize((start + 1)..<p.end("- bullet"), previous: 0..<0) == start..<p.end("- bullet"))
        // Shift-Left at the content start reaches the line above.
        #expect(p.rules.normalize((cs - 1)..<(cs + 3), previous: cs..<(cs + 3), move: .step) == (start - 1)..<(cs + 3))
        // Shift-Right from the end of the line above takes the newline and the marker.
        let end = p.end("plain")
        #expect(p.rules.normalize(end..<(end + 1), previous: end..<end, move: .step) == end..<cs)
    }

    @Test func pillIsOneStop() {
        let p = Page("# T\nsee [[Some page|p:01JD8Y2K]] on @2026-12-06 ok")
        let link = p.at("[[")..<p.end("]]")
        let date = p.at("@2026")..<p.end("@2026-12-06")
        for inside in (link.lowerBound + 1)..<link.upperBound {
            #expect(p.caret(inside, from: link.lowerBound) == link.upperBound..<link.upperBound)
            #expect(p.caret(inside, from: link.upperBound) == link.lowerBound..<link.lowerBound)
        }
        #expect(p.caret(date.lowerBound + 1, from: date.lowerBound, .step) == date.upperBound..<date.upperBound)
        #expect(p.caret(date.upperBound - 1, from: date.upperBound, .step) == date.lowerBound..<date.lowerBound)
        // A range takes a pill whole.
        #expect(p.rules.normalize(p.at("see")..<(link.lowerBound + 4), previous: 0..<0) == p.at("see")..<link.upperBound)
        #expect(p.rules.normalize((date.lowerBound + 3)..<p.end("ok"), previous: 0..<0) == date.lowerBound..<p.end("ok"))
    }

    @Test func marksAreAtomic() {
        let p = Page("# T\na **bold** z and [text](https://example.com) end")
        let o0 = p.at("**bold"), o1 = o0 + 2, c0 = p.end("**bold"), c1 = c0 + 2
        // One press crosses a mark.
        #expect(p.caret(o0 + 1, from: o0, .step) == o1..<o1)
        #expect(p.caret(o1 - 1, from: o1, .step) == o0..<o0)
        #expect(p.caret(c0 + 1, from: c0, .step) == c1..<c1)
        #expect(p.caret(c1 - 1, from: c1, .step) == c0..<c0)
        // A click after a closed span means after it; with the caret inside, the inner edge is its own spot.
        #expect(p.caret(c0, from: 0, .pointer) == c1..<c1)
        #expect(p.caret(c0, from: o1 + 1, .pointer) == c0..<c0)
        // All of the content takes the marks; part of it doesn't.
        #expect(p.rules.normalize(o1..<c0, previous: 0..<0) == o0..<c1)
        #expect(p.rules.normalize(o1..<(c0 - 1), previous: 0..<0) == o1..<(c0 - 1))
        // A web link's marks never show: its inner edges are no stops.
        let open = p.at("[text"), close = p.at("](https"), after = p.end("example.com)")
        #expect(p.caret(open + 1, from: open, .step) == (open + 2)..<(open + 2))
        #expect(p.caret(open + 1, from: open + 2, .step) == open..<open)
        #expect(p.caret(close, from: close - 1, .step) == after..<after)
        #expect(p.caret(after - 1, from: after, .step) == (close - 1)..<(close - 1))
        #expect(p.rules.normalize((open + 1)..<close, previous: 0..<0) == open..<after)
    }

    @Test func fencesAreNoStops() {
        let p = Page("# T\nabove\n```swift\nlet a = 1\n```\nbelow")
        let open = p.at("```swift"), close = p.at("```\nbelow"), code = p.at("let a")
        #expect(p.rules.leaves.isEmpty)
        // The opening marks: only the language is text.
        #expect(p.caret(open, from: open - 1, .step) == (open + 3)..<(open + 3))
        #expect(p.caret(open + 2, from: open + 3, .step) == (open - 1)..<(open - 1))
        #expect(p.caret(open + 1, from: code, .up) == (open + 3)..<(open + 3))
        // The closing fence: past it, in the direction of travel.
        #expect(p.caret(close, from: close - 1, .step) == p.at("below")..<p.at("below"))
        #expect(p.caret(close + 3, from: p.at("below"), .step) == (close - 1)..<(close - 1))
        #expect(p.caret(close + 1, from: 0, .pointer) == (close - 1)..<(close - 1))
        // A range that takes any of a fence takes the block; code alone is ordinary text.
        let whole = open..<(close + 3)
        #expect(p.rules.normalize((code + 2)..<(close + 2), previous: 0..<0) == whole)
        #expect(p.rules.normalize((code + 9)..<close, previous: 0..<0) == whole)
        #expect(p.rules.normalize(code..<(code + 9), previous: 0..<0) == code..<(code + 9))
        #expect(p.rules.normalize(code..<close, previous: 0..<0) == code..<close)
    }

    /// Editing a formula's source: the block is text until the caret leaves it.
    @Test func openSourceIsText() {
        let math = page.rules.leaves[1].range
        let inside = math.lowerBound + 4
        #expect(page.rules.normalize((inside + 1)..<(inside + 1), previous: inside..<inside, move: .step, openSource: true) == (inside + 1)..<(inside + 1))
        #expect(page.rules.normalize((inside + 1)..<(inside + 1), previous: inside..<inside, move: .step) == math)
    }
}
