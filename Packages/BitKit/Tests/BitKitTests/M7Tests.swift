import Foundation
import Testing
@testable import BitKit

/// M7, Editor and links: heading links, image width and captions, gallery
/// order, the revision diff.
@Suite struct M7Tests {

    /// M7-1: `p:id#Heading` links the page (the link index ignores the
    /// anchor); the heading resolves by its text, NFC and any case, the first
    /// match wins, and a heading the page lacks resolves to nothing (its top).
    @Test func headingLinksParseAndResolve() throws {
        let link = PageLink.markdown(id: "abc", title: "Trip", heading: "Day | 1")
        #expect(link == "[[Trip › Day - 1|p:abc#Day - 1]]")
        #expect(PageLink.markdown(id: "me", title: nil, heading: "Plan") == "[[Plan|p:me#Plan]]")

        let body = "# Notes\nSee \(link) and [[Trip|p:abc]].\n## 서울 *Day*\ntext\n## day - 1\n## Day - 1"
        let (links, _) = PageText.index(body)
        #expect(links.filter { $0.kind == .page }.map(\.target) == ["abc"])
        let line = MarkdownDocument(body).lines[1]
        let run = try #require(line.style.runs.first { $0.style.contains(.link) })
        #expect(PageLink.target(try #require(run.payload))! == ("abc", "Day - 1"))
        #expect(PageLink.target("p:abc")! == ("abc", nil))

        // NFC (decomposed Hangul from a file), any case, first match.
        let decomposed = "서울 day".decomposedStringWithCanonicalMapping
        let headings = PageHeadings.list(body)
        #expect(headings.map(\.text) == ["서울 Day", "day - 1", "Day - 1"])
        #expect(PageHeadings.location(of: decomposed, in: body) == headings[0].location)
        #expect(PageHeadings.location(of: "DAY - 1", in: body) == headings[1].location)
        #expect((body as NSString).substring(from: headings[1].location).hasPrefix("day - 1"))
        #expect(PageHeadings.location(of: "Gone", in: body) == nil)
        #expect(PageHeadings.slugs(headings) == ["서울-day", "day---1", "day---1-1"])
    }

    /// M7-3: `![name|320](src)` and `|320x200` set a width (height ignored);
    /// a line right after image lines that is wholly emphasized is their caption.
    @Test func imageWidthAndCaption() {
        let doc = MarkdownDocument("# T\n![a.png|320](blob:x)\n![b|200x100](blob:y)\n*One caption*\n![c|wide](blob:z)\n*part* of it\n![d](blob:w)\n\n*after a gap*")
        let l = doc.lines.map(\.style)
        #expect(l[1].imageWidth == 320 && l[2].imageWidth == 200 && l[4].imageWidth == nil)
        #expect(l[1].attachment(Array("![a.png|320](blob:x)".utf16))?.alt == "a.png")
        #expect(l[4].attachment(Array("![c|wide](blob:z)".utf16))?.alt == "c|wide")
        #expect(l[3].isCaption && l[3].block == .paragraph)
        #expect(!l[5].isCaption && !l[8].isCaption)
        // Editing the image line away re-reads the next line.
        var d = MarkdownDocument("# T\n![a](blob:x)\n*cap*")
        #expect(d.lines[2].style.isCaption)
        let edited = Array("# T\nxa](blob:x)\n*cap*".utf16)
        d.applyEdit(replacing: 4..<6, newLength: 1, in: edited)
        #expect(!d.lines[2].style.isCaption)
    }

    /// M7-4: moving an image line is one edit that reorders lines, in a gallery or out of it.
    @Test func galleryMoveIsOneEdit() throws {
        let text = "# T\n![a](blob:a)\n![b](blob:b)\n![c](blob:c)\n*cap*\npara" as NSString
        let doc = MarkdownDocument(text: text)
        func apply(_ e: TextEdit) -> String { text.replacingCharacters(in: NSRange(location: e.range.lowerBound, length: e.range.count), with: e.replacement) }
        let down = try #require(EditCommands.moveLine(text: text, document: doc, from: 1, to: 4))
        #expect(apply(down) == "# T\n![b](blob:b)\n![c](blob:c)\n![a](blob:a)\n*cap*\npara")
        #expect(text.length == apply(down).utf16.count && (apply(down) as NSString).substring(with: NSRange(location: down.selection.lowerBound, length: down.selection.count)) == "![a](blob:a)")
        let up = try #require(EditCommands.moveLine(text: text, document: doc, from: 3, to: 1))
        #expect(apply(up) == "# T\n![c](blob:c)\n![a](blob:a)\n![b](blob:b)\n*cap*\npara")
        let out = try #require(EditCommands.moveLine(text: text, document: doc, from: 2, to: 6))
        #expect(apply(out) == "# T\n![a](blob:a)\n![c](blob:c)\n*cap*\npara\n![b](blob:b)")
        #expect(EditCommands.moveLine(text: text, document: doc, from: 2, to: 3) == nil)

        let w = try #require(EditCommands.setImageWidth(text: text, document: doc, line: 2, width: 340))
        #expect(apply(w).contains("![b|340](blob:b)"))
        let cap = try #require(EditCommands.addCaption(text: text, document: doc, line: 1))
        #expect(cap.isNoOp && text.substring(with: NSRange(location: cap.selection.lowerBound, length: cap.selection.count)) == "cap")
    }

    /// M7-6: the revision diff's runs, removed before added at a change, long unchanged runs folded.
    @Test func revisionDiffRuns() {
        let same = (1...10).map { "s\($0)" }
        let old = (["# T", "a", "b"] + same + ["c"]).joined(separator: "\n")
        let new = (["# T", "a", "B"] + same + ["c", "d"]).joined(separator: "\n")
        let runs = ParagraphDiff.runs(from: old, to: new)
        #expect(runs == [
            .init(kind: .same, lines: ["# T", "a"]), .init(kind: .removed, lines: ["b"]), .init(kind: .added, lines: ["B"]),
            .init(kind: .same, lines: same + ["c"]), .init(kind: .added, lines: ["d"]),
        ])
        let items = ParagraphDiff.folded(runs)
        #expect(items[3] == .lines(.init(kind: .same, lines: ["s1", "s2"])))
        #expect(items[4] == .folded(count: 7))
        #expect(items[5] == .lines(.init(kind: .same, lines: ["s10", "c"])))
    }
}
