#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// The typing rules in the Mac editor: pairs and wraps, list numbers, smart punctuation and
/// text checking kept to prose, undo steps, English in code, attributes a restyle keeps.
@MainActor
@Suite struct TypingRuleTests {
    /// One pass of the run loop: the undo manager closes the event's group, as after a key press.
    private func endEvent() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

    @Test func typingWrapsAndPairs() throws {
        let e = HeadlessEditor("# T\nsome word here")
        e.focus()
        e.select(e.at("word"), length: 4)
        e.type("*")
        #expect(e.string == "# T\nsome *word* here")
        e.type("*")
        #expect(e.string == "# T\nsome **word** here")
        // `[[` brings `]]`, the closer is typed over, Backspace in an empty pair takes both.
        e.select(e.end("here"))
        e.type(" ")
        e.type("[")
        e.type("[")
        #expect(e.string.hasSuffix("here [[]]"))
        e.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(e.string.hasSuffix("here "))
        e.type("[")
        e.type("[")
        e.type("P")
        #expect(e.string.hasSuffix("here [[P]]"))
        #expect(e.text.engine.completionTrigger(caret: e.selection.location) == .link(range: e.at("[[")..<e.selection.location, query: "P"))
        e.type("]")
        e.type("]")
        #expect(e.string.hasSuffix("here [[P]]"))
        #expect(e.selection.location == (e.string as NSString).length)
        // A lone `*` stays one.
        e.type(" *")
        #expect(e.string.hasSuffix("[[P]] *"))
    }

    /// 4.3: Return in a page link being typed breaks the line after its `]]`.
    @Test func returnInsidePageLinkBreaksAfterIt() {
        let e = HeadlessEditor("# T\n- see ")
        e.focus()
        e.select((e.string as NSString).length)
        for c in ["[", "[", "P", "a"] { e.type(c) }
        #expect(e.string == "# T\n- see [[Pa]]")
        e.press(#selector(NSResponder.insertNewline(_:)))
        #expect(e.string == "# T\n- see [[Pa]]\n- ")
        #expect(e.selection.location == (e.string as NSString).length)
    }

    /// 4.2: deleting a line or indenting an item renumbers its list in the same undo step.
    @Test func renumbersAfterLineChanges() throws {
        let e = HeadlessEditor("# T\n1. a\n2. b\n3. c\n4. d")
        e.focus()
        let undo = try #require(e.text.undoManager)
        endEvent()
        // Delete the line `2. b` with its newline.
        e.select(e.at("2. b"), length: 5)
        e.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(e.string == "# T\n1. a\n2. c\n3. d")
        endEvent()
        undo.undo()
        #expect(e.string == "# T\n1. a\n2. b\n3. c\n4. d")
        endEvent()
        // Indent `3. c` under `2. b`: a new list from 1, the outer one closes up.
        e.select(e.end("3. c"))
        e.press(#selector(NSResponder.insertTab(_:)))
        #expect(e.string == "# T\n1. a\n2. b\n   1. c\n3. d")
        endEvent()
        undo.undo()
        #expect(e.string == "# T\n1. a\n2. b\n3. c\n4. d")
        // Typing a number doesn't renumber anything.
        e.select(e.end("4. d"))
        e.press(#selector(NSResponder.insertNewline(_:)))
        e.type("x")
        #expect(e.string == "# T\n1. a\n2. b\n3. c\n4. d\n5. x")
    }

    /// 4.6: smart quotes in prose, and `...` becomes …; one undo gives back what was typed.
    @Test func smartPunctuationIsItsOwnUndoStep() throws {
        let e = HeadlessEditor("# T\nwait")
        e.focus()
        e.text.isAutomaticDashSubstitutionEnabled = true
        e.text.isAutomaticQuoteSubstitutionEnabled = true
        let undo = try #require(e.text.undoManager)
        e.select(e.end("wait"))
        for c in ["." , ".", "."] { e.type(c); endEvent() }
        #expect(e.string == "# T\nwait\u{2026}")
        undo.undo()
        #expect(e.string == "# T\nwait...")
        e.select((e.string as NSString).length)
        for c in [" ", "\""] { e.type(c); endEvent() }
        #expect(e.string == "# T\nwait... \u{201C}")
        undo.undo()
        #expect(e.string == "# T\nwait... \"")
        // In code they stay as typed.
        let code = HeadlessEditor("# T\n`x`")
        code.focus()
        code.text.isAutomaticDashSubstitutionEnabled = true
        code.select(code.at("x"))
        code.text.isAutomaticQuoteSubstitutionEnabled = true
        for c in [".", ".", ".", "\""] { code.type(c) }
        #expect(code.string == "# T\n`...\"x`")
    }

    /// 4.6, 4.7, 4.8: AppKit's quotes, dashes, replacements and capitals land in prose only.
    @Test func textCheckingKeepsToProse() {
        let e = HeadlessEditor("# T\nsay \"hi\" `say \"x\"` https://a.b/it's [[Pa'ge]]\n- hello there\n```\nomw\n```\nomw")
        let text = e.string as NSString
        func keeps(_ result: NSTextCheckingResult) -> Bool { e.text.keepsSubstitution(result, in: text) }
        func r(_ needle: String, _ plus: Int = 0, _ length: Int = 1) -> NSRange { NSRange(location: e.at(needle, plus), length: length) }
        // AppKit's quotes and dashes never land: bit makes its own.
        #expect(!keeps(.quoteCheckingResult(range: r("\"hi"), replacementString: "\u{201C}")))
        #expect(!keeps(.dashCheckingResult(range: r("hi"), replacementString: "\u{2014}")))
        #expect(!keeps(.replacementCheckingResult(range: r("'s", -2, 4), replacementString: "x")))
        #expect(!keeps(.replacementCheckingResult(range: r("Pa'ge", 0, 2), replacementString: "x")))
        #expect(!keeps(.replacementCheckingResult(range: r("omw\n```", 0, 3), replacementString: "On my way!")))
        #expect(keeps(.replacementCheckingResult(range: NSRange(location: text.length - 3, length: 3), replacementString: "On my way!")))
        #expect(!keeps(.correctionCheckingResult(range: r("hello", 0, 5), replacementString: "Hello")))
        #expect(keeps(.correctionCheckingResult(range: r("there", 0, 5), replacementString: "their")))
        // The delegate drops them from AppKit's results.
        let results = [NSTextCheckingResult.replacementCheckingResult(range: r("omw\n```", 0, 3), replacementString: "On my way!"),
                       NSTextCheckingResult.replacementCheckingResult(range: NSRange(location: text.length - 3, length: 3), replacementString: "On my way!")]
        let kept = e.text.textView(e.text, didCheckTextIn: NSRange(location: 0, length: text.length), types: NSTextCheckingAllTypes,
                                   results: results, orthography: NSOrthography.defaultOrthography(forLanguage: "en"), wordCount: 0)
        #expect(kept.map(\.range) == [NSRange(location: text.length - 3, length: 3)])
        // And the capital after a list marker is switched off before checking.
        var types = NSTextCheckingAllTypes
        let options = e.text.textView(e.text, willCheckTextIn: r("hello", 0, 6), options: [:], types: &types)
        #expect(options[NSSpellChecker.OptionKey(rawValue: "AutomaticCapitalizationEnabled")] as? Bool == false)
        #expect(types & NSTextCheckingResult.CheckingType.quote.rawValue == 0)
    }

    /// 4.11: typing after a pause is undone on its own.
    @Test func undoStepsCloseAfterAPause() throws {
        let e = HeadlessEditor("# T\n")
        e.focus()
        let undo = try #require(e.text.undoManager)
        e.select((e.string as NSString).length)
        for c in ["a", "b"] { e.type(c); endEvent() }
        e.text.lastTypingTime -= 2
        for c in [" ", "c", "d"] { e.type(c); endEvent() }
        #expect(e.string == "# T\nab cd")
        undo.undo()
        #expect(e.string == "# T\nab")
    }

    /// 4.10: the caret in code allows Roman keyboards only, and gives the choice back after.
    @Test func codeAllowsRomanInputOnly() throws {
        let e = HeadlessEditor("# T\ntext `code` more\n```\nfenced\n```")
        e.focus()
        let context = try #require(e.text.inputContext)
        e.select(e.at("ode"))
        #expect(context.allowedInputSourceLocales == [NSAllRomanInputSourcesLocaleIdentifier])
        e.select(e.at("fenced", 2))
        #expect(context.allowedInputSourceLocales == [NSAllRomanInputSourcesLocaleIdentifier])
        e.select(e.at("more", 2))
        #expect(context.allowedInputSourceLocales == nil)
    }

    /// 7.1: dictation alternatives and autocorrection marks survive a restyle of their line.
    @Test func restyleKeepsSystemAttributes() throws {
        let e = HeadlessEditor("# T\nsome dictated words here")
        e.focus()
        let storage = try #require(e.text.textStorage)
        let word = NSRange(location: e.at("dictated"), length: 8)
        let alternatives = NSTextAlternatives(primaryString: "dictated", alternativeStrings: ["dedicated"])
        storage.addAttribute(.textAlternatives, value: alternatives, range: word)
        storage.addAttribute(NSAttributedString.Key("NSTextCorrection"), value: "dictaded", range: word)
        // Typing on the line restyles it (and moving the caret in and out reveals and hides).
        e.select(e.end("here"))
        e.type("!")
        e.select(e.at("some"))
        e.select(e.end("here!"))
        #expect((storage.attribute(.textAlternatives, at: word.location, effectiveRange: nil) as? NSTextAlternatives)?.alternativeStrings == ["dedicated"])
        #expect(storage.attribute(NSAttributedString.Key("NSTextCorrection"), at: word.location + 2, effectiveRange: nil) as? String == "dictaded")
    }
}
#endif
