import Foundation
import Testing
@testable import BitKit

/// Editor commands: each one is a single text edit both apps apply.
@Suite struct EditCommandTests {

    private func apply(_ e: TextEdit, to text: NSString) -> String {
        text.replacingCharacters(in: NSRange(location: e.range.lowerBound, length: e.range.count), with: e.replacement)
    }

    /// Format ▸ Bulleted List over two lines, then again (it toggles back); the title and a code
    /// line are never touched; numbers count from 1; a nested item keeps its indent; a checked
    /// task made a task again goes back to body text. `/` opens slash commands only at a line
    /// start or after a space, and a command rewrites the line as plain markdown.
    @Test func lineFormatsAndSlashCommands() throws {
        do {
            func format(_ f: EditCommands.LineFormat, _ text: String, _ selection: Range<Int>) -> String? {
                let ns = text as NSString
                return EditCommands.setLineFormat(f, text: ns, document: MarkdownDocument(text: ns), selection: selection).map { apply($0, to: ns) }
            }
            let text = "# Title\nmilk\neggs\n```\ncode\n```\n"
            let all = 0..<(text as NSString).length
            let bullets = try #require(format(.bullet, text, all))
            #expect(bullets == "# Title\n- milk\n- eggs\n```\ncode\n```\n")
            #expect(format(.bullet, bullets, all) == text)
            #expect(format(.numbered, bullets, all) == "# Title\n1. milk\n2. eggs\n```\ncode\n```\n")
            // The selection ends at the start of "eggs": only "milk" changes.
            #expect(format(.heading, text, 8..<13) == "# Title\n## milk\neggs\n```\ncode\n```\n")
            #expect(format(.quote, "# T\n  - [x] done\n", 6..<6) == "# T\n> done\n")
            #expect(format(.task, "# T\n  - [x] done\n", 6..<6) == "# T\ndone\n")
            #expect(format(.task, "# T\n  - done\n", 6..<6) == "# T\n  - [ ] done\n")
            #expect(format(.heading, "# T\n", 1..<1) == nil)                      // the title line
        }
        do {
            func run(_ text: String, _ command: SlashCommand) throws -> String {
                let ns = text as NSString
                let doc = MarkdownDocument(text)
                let trigger = try #require(EditCommands.completionTrigger(text: ns, document: doc, caret: ns.length))
                guard case .slash = trigger else { Testing.Issue.record("not a slash trigger: \(trigger)"); return text }
                return apply(try #require(EditCommands.slash(command, text: ns, document: doc, trigger: trigger.range)), to: ns)
            }
            #expect(try run("# T\n/ta", .table) == "# T\n| Column | Column |\n| --- | --- |\n|  |  |")
            #expect(try run("# T\nBuy milk /task", .task) == "# T\n- [ ] Buy milk")
            #expect(try run("# T\n- /h", .heading) == "# T\n## ")
            #expect(try run("# T\nE = mc /math", .math) == "# T\nE = mc\n$$\n\n$$")
            #expect(try run("# T\n오늘 /날짜", .date) == "# T\n오늘 @")
            for text in ["# T\nand/or", "# T\nhttps://x", "# T\n`a /b`", "# T\n/two words"] {
                let ns = text as NSString
                let t = EditCommands.completionTrigger(text: ns, document: MarkdownDocument(text), caret: ns.length)
                if case .slash = t { Testing.Issue.record("\(text) opened slash commands") }
            }
            #expect(SlashCommand.matches("표").first == .table)
            #expect(SlashCommand.matches("todo").first == .task)
        }
    }

    /// ⌘B and ⌘I on a selection that holds the marks (a range over a whole span takes them) unwrap
    /// inside it; italic on a bold selection still wraps.
    @Test func wrapUnwrapsASelectionThatHoldsItsMarks() {
        func wrap(_ text: String, _ marker: String) -> (String, Range<Int>) {
            let ns = text as NSString
            let e = EditCommands.wrap(text: ns, selection: 2..<(ns.length - 2), marker: marker)
            return (apply(e, to: ns), e.selection)
        }
        #expect(wrap("a **bold** b", "**") == ("a bold b", 2..<6))
        #expect(wrap("a *it* b", "*") == ("a it b", 2..<4))
        #expect(wrap("a ~~gone~~ b", "~~") == ("a gone b", 2..<6))
        #expect(wrap("a ***both*** b", "**").0 == "a *both* b")
        #expect(wrap("a ***both*** b", "*").0 == "a **both** b")
        #expect(wrap("a **bold** b", "*").0 == "a ***bold*** b")
        #expect(wrap("a plain b", "**").0 == "a **plain** b")
    }

    /// Moving an image line is one edit that reorders lines, in a gallery or out of it; an
    /// image's width and caption are edits of their own.
    @Test func imageLineMovesWidthAndCaption() throws {
        let text = "# T\n![a](blob:a)\n![b](blob:b)\n![c](blob:c)\n*cap*\npara" as NSString
        let doc = MarkdownDocument(text: text)
        let down = try #require(EditCommands.moveLine(text: text, document: doc, from: 1, to: 4))
        #expect(apply(down, to: text) == "# T\n![b](blob:b)\n![c](blob:c)\n![a](blob:a)\n*cap*\npara")
        #expect(text.length == apply(down, to: text).utf16.count
                && (apply(down, to: text) as NSString).substring(with: NSRange(location: down.selection.lowerBound, length: down.selection.count)) == "![a](blob:a)")
        let up = try #require(EditCommands.moveLine(text: text, document: doc, from: 3, to: 1))
        #expect(apply(up, to: text) == "# T\n![c](blob:c)\n![a](blob:a)\n![b](blob:b)\n*cap*\npara")
        let out = try #require(EditCommands.moveLine(text: text, document: doc, from: 2, to: 6))
        #expect(apply(out, to: text) == "# T\n![a](blob:a)\n![c](blob:c)\n*cap*\npara\n![b](blob:b)")
        #expect(EditCommands.moveLine(text: text, document: doc, from: 2, to: 3) == nil)

        let w = try #require(EditCommands.setImageWidth(text: text, document: doc, line: 2, width: 340))
        #expect(apply(w, to: text).contains("![b|340](blob:b)"))
        let cap = try #require(EditCommands.addCaption(text: text, document: doc, line: 1))
        #expect(cap.isNoOp && text.substring(with: NSRange(location: cap.selection.lowerBound, length: cap.selection.count)) == "cap")
    }
}
