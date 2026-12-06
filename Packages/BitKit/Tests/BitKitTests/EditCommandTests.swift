import Foundation
import Testing
@testable import BitKit

/// Editor commands: each one is a single text edit both apps apply.
@Suite struct EditCommandTests {

    private func apply(_ e: TextEdit, to text: NSString) -> String {
        text.replacingCharacters(in: NSRange(location: e.range.lowerBound, length: e.range.count), with: e.replacement)
    }

    /// Return with the caret right after `before` (its first occurrence): the text and the caret after it.
    private func pressReturn(_ text: String, after before: String) -> (text: String, caret: Int)? {
        let ns = text as NSString
        let caret = NSMaxRange(ns.range(of: before))
        return EditCommands.newline(text: ns, document: MarkdownDocument(text: ns), selection: caret..<caret)
            .map { (apply($0, to: ns), $0.selection.lowerBound) }
    }

    /// P-13: Return inside an ordered list renumbers the items after it (its own level only).
    @Test func returnRenumbersOrderedList() throws {
        let r = try #require(pressReturn("# T\n1. a\n2. b\n   - nested\n3. c\n\n4. apart", after: "1. a"))
        #expect(r.text == "# T\n1. a\n2. \n3. b\n   - nested\n4. c\n\n4. apart")
        #expect(r.caret == ("# T\n1. a\n2. " as NSString).length)
        // In the middle of an item: the rest of it moves to the new item.
        #expect(pressReturn("# T\n1. ab\n2. c", after: "1. a")?.text == "# T\n1. a\n2. b\n3. c")
        // A nested list renumbers its own level and leaves the outer one.
        #expect(pressReturn("# T\n1. a\n   1. x\n   2. y\n2. b", after: "1. x")?.text == "# T\n1. a\n   1. x\n   2. \n   3. y\n2. b")
        // The last item: nothing below changes.
        #expect(pressReturn("# T\n1. a\n2. b\ntext", after: "2. b")?.text == "# T\n1. a\n2. b\n3. \ntext")
    }

    /// P-14: Return at the start of a heading's text opens a line above it; the heading stays a heading.
    @Test func returnAtHeadingStartKeepsHeading() throws {
        let r = try #require(pressReturn("# T\ntext\n## Head\nmore", after: "## "))
        #expect(r.text == "# T\ntext\n\n## Head\nmore")
        #expect(r.caret == ("# T\ntext\n\n## " as NSString).length)
        // Inside or at the end of the heading, and on the title: the platform's own Return.
        #expect(pressReturn("# T\n## Head", after: "## He") == nil)
        #expect(pressReturn("# T\n## Head", after: "## Head") == nil)
        #expect(pressReturn("# Title\ntext", after: "# ") == nil)
    }

    /// Q-02: Return inside a bold span never leaves its marks as text on two lines. At the
    /// inner end the break goes after the closing marks; at the inner start before the opening
    /// ones; in the middle the span is closed and opened again.
    @Test func returnInsideSpanKeepsMarksWhole() throws {
        let end = try #require(pressReturn("# T\nzzz**abc**", after: "zzz**abc"))
        #expect(end.text == "# T\nzzz**abc**\n")
        #expect(end.caret == ("# T\nzzz**abc**\n" as NSString).length)
        #expect(pressReturn("# T\nzzz**abc** tail", after: "zzz**abc")?.text == "# T\nzzz**abc**\n tail")
        let start = try #require(pressReturn("# T\nzzz**abc**", after: "zzz**"))
        #expect(start.text == "# T\nzzz\n**abc**")
        let middle = try #require(pressReturn("# T\n**ab*cd*ef**", after: "**ab*c"))
        #expect(middle.text == "# T\n**ab*c***\n***d*ef**")
        #expect(middle.caret == ("# T\n**ab*c***\n***" as NSString).length)
        // In a list: the item continues, the marks stay whole.
        #expect(pressReturn("# T\n- **ab**", after: "- **ab")?.text == "# T\n- **ab**\n- ")
        #expect(pressReturn("# T\n- **ab**", after: "- **a")?.text == "# T\n- **a**\n- **b**")
        // Outside any span: the platform's own Return.
        #expect(pressReturn("# T\nplain **b** text", after: "plain") == nil)
    }

    /// Q-08: typing over a selected, fully bold word keeps it bold; the caret ends inside the span.
    @Test func typingOverWholeSpanKeepsMarks() throws {
        func type(_ text: String, over needle: String, _ typed: String) -> (text: String, caret: Int)? {
            let ns = text as NSString
            let r = ns.range(of: needle)
            let rules = SelectionRules(document: MarkdownDocument(text: ns), text: ns)
            return EditCommands.typeOverSpan(text: ns, rules: rules, selection: r.location..<NSMaxRange(r), typed: typed)
                .map { (apply($0, to: ns), $0.selection.lowerBound) }
        }
        let bold = try #require(type("# T\nsay **word** now", over: "**word**", "Q"))
        #expect(bold.text == "# T\nsay **Q** now")
        #expect(bold.caret == ("# T\nsay **Q" as NSString).length)
        #expect(type("# T\n***both*** x", over: "***both***", "z")?.text == "# T\n***z*** x")
        #expect(type("# T\na ==hi== b", over: "==hi==", "")?.text == "# T\na ==== b")
        // Not a whole span: an ordinary replacement.
        #expect(type("# T\nsay **word** now", over: "say", "Q") == nil)
        #expect(type("# T\nsay **word** now", over: "**word** now", "Q") == nil)
        #expect(type("# T\nsay **word** now", over: "word", "Q") == nil)
    }

    /// P-15: Return inside a code block keeps the line's indentation.
    @Test func returnInCodeKeepsIndent() throws {
        let r = try #require(pressReturn("# T\n```\nif x {\n    call()\n}\n```", after: "call()"))
        #expect(r.text == "# T\n```\nif x {\n    call()\n    \n}\n```")
        #expect(r.caret == ("# T\n```\nif x {\n    call()\n    " as NSString).length)
        // A tab stays a tab; an unindented line is the platform's own Return.
        #expect(pressReturn("# T\n```\n\tx = 1\n```", after: "x = 1")?.text == "# T\n```\n\tx = 1\n\t\n```")
        #expect(pressReturn("# T\n```\nif x {\n```", after: "if x {") == nil)
        // In the middle of the indentation: only what is before the caret repeats.
        #expect(pressReturn("# T\n```\n    call()\n```", after: "```\n  ")?.text == "# T\n```\n  \n    call()\n```")
    }

    /// P-12: Tab or Shift-Tab that changes nothing is no edit (and so no undo step).
    @Test func tabThatChangesNothingIsNoEdit() throws {
        func tab(_ text: String, at needle: String, outdent: Bool = false) -> TextEdit? {
            let ns = text as NSString
            let caret = NSMaxRange(ns.range(of: needle))
            return EditCommands.indent(text: ns, document: MarkdownDocument(text: ns), selection: caret..<caret, outdent: outdent)
        }
        #expect(tab("# T\n- one\n- two", at: "- one")?.isNoOp == true)                 // the first item has nothing to go under
        #expect(tab("# T\n- one\n  - two", at: "- two")?.isNoOp == true)               // already one level deeper
        #expect(tab("# T\n- one", at: "- one", outdent: true)?.isNoOp == true)         // already at the left edge
        #expect(tab("# T\n- one\n- two", at: "- two")?.isNoOp == false)
        #expect(tab("# T\ntext", at: "text") == nil)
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
            let e = EditCommands.wrap(text: ns, document: MarkdownDocument(text: ns), selection: 2..<(ns.length - 2), marker: marker)
            return (apply(e, to: ns), e.selection)
        }
        #expect(wrap("a **bold** b", "**") == ("a bold b", 2..<6))
        #expect(wrap("a *it* b", "*") == ("a it b", 2..<4))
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

    /// ⌘B / ⌘I / code work from the parsed spans: a selection inside or equal to a span (its
    /// markers included) toggles it off, a partial overlap merges or splits, each selected line
    /// wraps its own content after its block marker, and a caret in a word wraps the word.
    /// `«…»` is the selection and `‸` the caret, before and after.
    @Test func wrapToggles() {
        func marked(_ s: String) -> (text: String, selection: Range<Int>) {
            var out = "", lo = 0, hi = 0
            for ch in s {
                switch ch {
                case "«": lo = out.utf16.count
                case "»": hi = out.utf16.count
                case "‸": lo = out.utf16.count; hi = lo
                default: out.append(ch)
                }
            }
            return (out, lo..<hi)
        }
        func show(_ text: String, _ selection: Range<Int>) -> String {
            let u = Array(text.utf16)
            let a = String(decoding: u[..<selection.lowerBound], as: UTF16.self)
            let b = String(decoding: u[selection], as: UTF16.self)
            let c = String(decoding: u[selection.upperBound...], as: UTF16.self)
            return selection.isEmpty ? a + "‸" + c : a + "«" + b + "»" + c
        }
        let cases: [(marker: String, before: String, after: String)] = [
            ("**", "# T\na **«bold»** z", "# T\na «bold» z"),                 // inside the markers
            ("**", "# T\na «**bold**» z", "# T\na «bold» z"),                 // the markers included
            ("**", "# T\n«a **bo»ld** z", "# T\n**«a bo»ld** z"),             // partial overlap merges
            ("**", "# T\na **b«ol»d** z", "# T\na **b**«ol»**d** z"),         // part of a span splits it
            ("**", "# T\n«one\ntwo»", "# T\n**«one**\n**two»**"),             // each line on its own
            ("**", "# T\n«- one\n- two»", "# T\n- **«one**\n- **two»**"),     // after each block marker
            ("**", "# T\n«**one**\n**two**»", "# T\n«one\ntwo»"),             // and back
            ("**", "# T\n- [ ] «buy milk»", "# T\n- [ ] **«buy milk»**"),
            ("**", "# T\nwo‸rd", "# T\n**wo‸rd**"),                           // a caret in a word
            ("**", "# T\n한국‸어 단어", "# T\n**한국‸어** 단어"),
            ("**", "# T\na **bo‸ld** z", "# T\na bo‸ld z"),                   // a caret in a span
            ("**", "# T\nab ‸", "# T\nab **‸**"),                             // no word: a pair
            ("**", "# T\n«ab »cd", "# T\n**«ab»** cd"),                       // spaces stay outside
            ("**", "# T\na *«it»* z", "# T\na ***«it»*** z"),                 // bold on italic
            ("*", "# T\na *«it»* z", "# T\na «it» z"),
            ("*", "# T\na **«bold»** z", "# T\na ***«bold»*** z"),            // italic on bold, not half of it
            ("`", "# T\na «`x`» b", "# T\na «x» b"),
            ("**", "# T\na __«bold»__ z", "# T\na «bold» z"),                 // underscores too
            ("**", "# T\nsee [[Pa«ge|p:1]] now»", "# T\nsee **«[[Page|p:1]] now»**"), // never half a link
            ("**", "# T\n«| a | b |\n| - | - |\n| 1 | 2 |»",                  // table cells, not the pipes
             "# T\n| **«a** | **b** |\n| - | - |\n| **1** | **2»** |"),
        ]
        for c in cases {
            let (text, selection) = marked(c.before)
            let ns = text as NSString
            let edit = EditCommands.wrap(text: ns, document: MarkdownDocument(text: ns), selection: selection, marker: c.marker)
            let result = show(apply(edit, to: ns), edit.selection)
            #expect(result == c.after, "\(c.marker) on \(c.before.debugDescription)")
        }
    }
}
