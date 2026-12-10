import Foundation
import Testing
@testable import BitKit

/// Typing rules: pairs and wraps, Return that keeps a structure, smart punctuation, list numbers.
@Suite struct TypingRulesTests {

    /// `text` with `|` as the caret (or `«…»` as the selection): the text, and the selection.
    private func parse(_ marked: String) -> (NSString, Range<Int>) {
        var s = marked as NSString
        if s.range(of: "«").location != NSNotFound {
            let a = s.range(of: "«").location
            s = s.replacingCharacters(in: NSRange(location: a, length: 1), with: "") as NSString
            let b = s.range(of: "»").location
            s = s.replacingCharacters(in: NSRange(location: b, length: 1), with: "") as NSString
            return (s, a..<b)
        }
        let c = s.range(of: "|", options: .backwards).location
        return (s.replacingCharacters(in: NSRange(location: c, length: 1), with: "") as NSString, c..<c)
    }

    /// The text after `edit`, with `|` at its caret or `«…»` around its selection.
    private func show(_ edit: TextEdit?, on text: NSString) -> String? {
        guard let edit else { return nil }
        let out = text.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.replacement) as NSString
        if edit.selection.isEmpty { return out.replacingCharacters(in: NSRange(location: edit.selection.lowerBound, length: 0), with: "|") }
        let marked = out.replacingCharacters(in: NSRange(location: edit.selection.upperBound, length: 0), with: "»") as NSString
        return marked.replacingCharacters(in: NSRange(location: edit.selection.lowerBound, length: 0), with: "«")
    }

    private func type(_ key: String, _ marked: String) -> String? {
        let (text, sel) = parse(marked)
        return show(TypingRules.typed(key, text: text, document: MarkdownDocument(text: text), selection: sel), on: text)
    }

    @Test func wrapsSelection() {
        #expect(type("*", "# T\nsome «word» here") == "# T\nsome *«word»* here")
        #expect(type("_", "# T\nsome «word» here") == "# T\nsome _«word»_ here")
        #expect(type("`", "# T\nsome «word» here") == "# T\nsome `«word»` here")
        #expect(type("=", "# T\nsome «word» here") == "# T\nsome ==«word»== here")
        #expect(type("~", "# T\nsome «word» here") == "# T\nsome ~~«word»~~ here")
        #expect(type("[", "# T\nsome «word» here") == "# T\nsome [«word»] here")
        #expect(type("(", "# T\nsome «word» here") == "# T\nsome («word») here")
        // Typed again: bold, a page link; `==` and `~~` come off.
        #expect(type("*", "# T\nsome *«word»* here") == "# T\nsome **«word»** here")
        #expect(type("[", "# T\nsome [«word»] here") == "# T\nsome [[«word»]] here")
        #expect(type("=", "# T\nsome ==«word»== here") == "# T\nsome «word» here")
        // Spaces at the ends and the block marker stay outside.
        #expect(type("*", "# T\n- «item text »") == "# T\n- *«item text»* ")
        #expect(type("*", "# T\n«- item»") == "# T\n- *«item»*")
        // Not in code, not across lines, not for other keys.
        #expect(type("*", "# T\n```\n«code»\n```") == nil)
        #expect(type("*", "# T\n«one\ntwo»") == nil)
        #expect(type("a", "# T\nsome «word» here") == nil)
    }

    @Test func pairsAndClosers() {
        // `[[` brings `]]`; a lone `[`, `*` or `_` brings nothing.
        #expect(type("[", "# T\nsee [|") == "# T\nsee [[|]]")
        #expect(type("[", "# T\nsee [| now") == "# T\nsee [[|]] now")
        #expect(type("[", "# T\nsee |") == nil)
        #expect(type("[", "# T\nsee [|word") == nil)
        #expect(type("*", "# T\nsee |") == nil)
        #expect(type("_", "# T\nsee |") == nil)
        #expect(type("[", "# T\n`a [|`") == nil)
        // Its closer is stepped over, both brackets.
        #expect(type("]", "# T\nsee [[Page|]]") == "# T\nsee [[Page]|]")
        #expect(type("]", "# T\nsee [[Page]|]") == "# T\nsee [[Page]]|")
        #expect(type("]", "# T\nsee [x|]") == nil)
        // `$$` alone on a line brings its closer, which is stepped over too.
        #expect(type("$", "# T\n$|") == "# T\n$$|$$")
        #expect(type("$", "# T\ncost $|") == nil)
        #expect(type("$", "# T\n$$x^2|$$") == "# T\n$$x^2$|$")
        #expect(type("$", "# T\n$$x^2$|$") == "# T\n$$x^2$$|")
        #expect(type("$", "# T\n$$\nx\n$|") == nil)
    }

    @Test func backspaceDeletesEmptyPair() {
        func back(_ marked: String) -> String? {
            let (text, sel) = parse(marked)
            return show(TypingRules.deletePair(text: text, document: MarkdownDocument(text: text), selection: sel), on: text)
        }
        #expect(back("# T\nsee [[|]]") == "# T\nsee |")
        #expect(back("# T\n$$|$$") == "# T\n|")
        #expect(back("# T\nsee [[a|]]") == nil)
        #expect(back("# T\nsee [|]") == nil)
    }

    @Test func returnKeepsStructure() {
        func ret(_ marked: String) -> String? {
            let (text, sel) = parse(marked)
            return show(EditCommands.newline(text: text, document: MarkdownDocument(text: text), selection: sel), on: text)
        }
        // A page link stays whole: the line breaks after it.
        #expect(ret("# T\nsee [[Pa|ge]] now") == "# T\nsee [[Page]]\n| now")
        #expect(ret("# T\n- see [[Pa|ge]]") == "# T\n- see [[Page]]\n- |")
        // An open fence closes below the new line; a closed one doesn't.
        #expect(ret("# T\n```swift|") == "# T\n```swift\n|\n```")
        #expect(ret("# T\n~~~|\ntext") == "# T\n~~~\n|\n~~~\ntext")
        #expect(ret("# T\n```|\ncode\n```") == nil)
        // Display math the same, and `$$|$$` becomes a block.
        #expect(ret("# T\n$$|") == "# T\n$$\n|\n$$")
        #expect(ret("# T\n$$|$$") == "# T\n$$\n|\n$$")
        #expect(ret("# T\n$$|\nx\n$$") == nil)
    }

    @Test func linkPickTakesTheCloser() {
        let text = "# T\nsee [[Pa]] now" as NSString
        let start = text.range(of: "[[").location
        #expect(TypingRules.linkReplacementRange(text: text, trigger: start..<(start + 4)) == start..<(start + 6))
        let open = "# T\nsee [[Pa now" as NSString
        #expect(TypingRules.linkReplacementRange(text: open, trigger: start..<(start + 4)) == start..<(start + 4))
        // `[[que|]]` is still being typed: completion follows it.
        let typed = "# T\nsee [[que]]" as NSString
        let caret = typed.range(of: "que").location + 3
        #expect(EditCommands.completionTrigger(text: typed, document: MarkdownDocument(text: typed), caret: caret)
            == .link(range: start..<caret, query: "que"))
    }

    @Test func contexts() {
        let text = "# T\nplain `code` and `open\n```\nfenced\n```\n$x^2$ [a](https://x.com/it) [[Page|p:abc]] https://a.b/c <div class=\"x\">" as NSString
        let doc = MarkdownDocument(text: text)
        func at(_ needle: String, _ plus: Int = 0) -> TypingRules.Context {
            TypingRules.context(text: text, document: doc, at: text.range(of: needle).location + plus)
        }
        #expect(at("plain", 2) == .prose)
        #expect(at("code`", 2) == .code)
        #expect(at("open", 2) == .code)
        #expect(at("fenced", 2) == .code)
        #expect(at("x^2", 1) == .math)
        #expect(at("https://x.com", 3) == .address)
        #expect(at("[a]", 2) == .prose)
        #expect(at("Page", 2) == .address)
        #expect(at("https://a.b", 5) == .address)
        #expect(at("class", 2) == .address)
    }

    @Test func smartPunctuation() {
        /// The text with `typed` inserted at the caret, then smart punctuation run on it.
        func typed(_ key: String, _ marked: String, _ options: TypingRules.Punctuation = [.quotes, .dashes, .ellipsis]) -> String {
            let (text, sel) = parse(marked)
            let after = text.replacingCharacters(in: NSRange(location: sel.lowerBound, length: 0), with: key) as NSString
            let caret = sel.lowerBound + (key as NSString).length
            return show(TypingRules.smartPunctuation(text: after, document: MarkdownDocument(text: after), caret: caret, options: options), on: after)
                ?? (after.replacingCharacters(in: NSRange(location: caret, length: 0), with: "|"))
        }
        #expect(typed("\"", "# T\nsay |") == "# T\nsay \u{201C}|")
        #expect(typed("\"", "# T\nsay \u{201C}hi|") == "# T\nsay \u{201C}hi\u{201D}|")
        #expect(typed("'", "# T\nit|") == "# T\nit\u{2019}|")
        #expect(typed("'", "# T\n(|") == "# T\n(\u{2018}|")
        #expect(typed(".", "# T\nwait..|") == "# T\nwait\u{2026}|")
        #expect(typed(".", "# T\nwait...|") == "# T\nwait....|")
        #expect(typed(" ", "# T\na --|") == "# T\na \u{2014} |")
        #expect(typed("b", "# T\na--|") == "# T\na\u{2014}b|")
        // Never in code, math, addresses, a rule or a table being typed, or with the option off.
        #expect(typed("\"", "# T\n`say |`") == "# T\n`say \"|`")
        #expect(typed("\"", "# T\n```\nsay |\n```") == "# T\n```\nsay \"|\n```")
        #expect(typed("'", "# T\nhttps://x.com/it|") == "# T\nhttps://x.com/it'|")
        #expect(typed("-", "# T\n--|") == "# T\n---|")
        #expect(typed(" ", "# T\n--|") == "# T\n-- |")
        #expect(typed("\"", "# T\n<a href=|") == "# T\n<a href=\"|")
        #expect(typed("\"", "# T\nsay |", [.dashes]) == "# T\nsay \"|")
    }

    @Test func keepsCaseAfterMarkers() {
        let text = "# T\n- hello\n1. world\n> quote\n- [ ] task\nplain text\n- two words" as NSString
        let doc = MarkdownDocument(text: text)
        func keeps(_ needle: String) -> Bool { TypingRules.keepsCase(text: text, document: doc, at: text.range(of: needle).location) }
        #expect(keeps("hello"))
        #expect(keeps("world"))
        #expect(keeps("quote"))
        #expect(keeps("task"))
        #expect(!keeps("plain"))
        #expect(!keeps("words"))
    }

    @Test func renumbersLists() {
        /// Renumbers `text` after an edit on the lines holding `needle`.
        func renumber(_ s: String, edited needle: String, previous: (indent: Int, number: Int)? = nil) -> String {
            let text = s as NSString
            let doc = MarkdownDocument(text: text)
            let r = text.range(of: needle)
            let lines = doc.lineIndices(touching: r.location..<NSMaxRange(r))
            guard let edit = TypingRules.renumber(text: text, document: doc, lines: lines, previousStart: previous, selection: 0..<0) else { return s }
            return text.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.replacement)
        }
        // A line deleted from the middle, and the first one (the list kept its start).
        #expect(renumber("# T\n1. a\n3. c\n4. d", edited: "3. c") == "# T\n1. a\n2. c\n3. d")
        #expect(renumber("# T\n2. b\n3. c", edited: "2. b", previous: (0, 1)) == "# T\n1. b\n2. c")
        // Indented under the item above: a new list from 1, and the outer one closes up.
        #expect(renumber("# T\n1. a\n   2. b\n3. c", edited: "2. b", previous: (0, 1)) == "# T\n1. a\n   1. b\n2. c")
        // Outdented: it joins the outer list.
        #expect(renumber("# T\n1. a\n1. b\n2. c", edited: "1. b", previous: (3, 1)) == "# T\n1. a\n2. b\n3. c")
        // A list that starts elsewhere keeps its start; another list is left alone.
        #expect(renumber("# T\n5. a\n7. b\n\n1. x\n1. y", edited: "7. b") == "# T\n5. a\n6. b\n\n1. x\n1. y")
        // Already right: nothing.
        let text = "# T\n1. a\n2. b" as NSString
        let doc = MarkdownDocument(text: text)
        #expect(TypingRules.renumber(text: text, document: doc, lines: 1...2, selection: 0..<0) == nil)
        // The selection moves with the digits.
        let long = "# T\n9. a\n9. b\nend" as NSString
        let caret = long.range(of: "b").location
        let edit = TypingRules.renumber(text: long, document: MarkdownDocument(text: long), lines: 2...2, selection: caret..<caret)
        #expect(edit?.selection == (caret + 1)..<(caret + 1))
    }

    @Test func listStartBeforeEdit() {
        let doc = MarkdownDocument("# T\n3. a\n   - x\n4. b\ntext")
        let text = "# T\n3. a\n   - x\n4. b\ntext" as NSString
        #expect(TypingRules.listStart(document: doc, at: text.range(of: "4. b").location).map { [$0.indent, $0.number] } == [0, 3])
        #expect(TypingRules.listStart(document: doc, at: text.range(of: "text").location) == nil)
    }
}
