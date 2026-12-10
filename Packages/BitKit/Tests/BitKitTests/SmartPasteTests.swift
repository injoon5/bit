import Foundation
import Testing
@testable import BitKit

/// Smart paste (ideas 0.5): a web address pasted over selected words links them.
@Suite struct SmartPasteTests {

    /// The edit after the plain paste of the address over `selected` in `text`, applied.
    private func linked(_ text: String, selecting selected: String, paste: String) -> String? {
        let ns = text as NSString
        let r = ns.range(of: selected)
        guard let url = SmartPaste.webURL(in: paste),
              let edit = SmartPaste.linkOverSelection(url, text: ns, document: MarkdownDocument(text),
                                                      selection: r.location..<NSMaxRange(r)) else { return nil }
        let afterPlain = ns.replacingCharacters(in: r, with: url) as NSString
        #expect(edit.selection.isEmpty)
        return afterPlain.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count),
                                              with: edit.replacement)
    }

    @Test func addressOverWordsLinksThem() {
        #expect(linked("# T\nread the docs today", selecting: "the docs", paste: "https://example.com/a?b=1")
                == "# T\nread [the docs](https://example.com/a?b=1) today")
        // Spaces the selection took in stay outside; surrounding whitespace in the paste is dropped.
        #expect(linked("# T\nread the docs today", selecting: " docs ", paste: " https://x.dev\n")
                == "# T\nread the [docs](https://x.dev) today")
        #expect(linked("# T\n- [ ] write him", selecting: "him", paste: "mailto:a@b.co") == "# T\n- [ ] write [him](mailto:a@b.co)")
        // Unbalanced parentheses can't end the link early.
        #expect(linked("# T\nsee this", selecting: "this", paste: "https://w.org/a_(b") == "# T\nsee [this](https://w.org/a_%28b)")
        #expect(linked("# T\nsee this", selecting: "this", paste: "https://w.org/a_(b)") == "# T\nsee [this](https://w.org/a_(b))")
    }

    @Test func otherPastesStayPlain() {
        // Not one address.
        #expect(linked("# T\nread docs", selecting: "docs", paste: "see https://x.dev") == nil)
        #expect(linked("# T\nread docs", selecting: "docs", paste: "x.dev") == nil)
        #expect(linked("# T\nread docs", selecting: "docs", paste: "ftp://x.dev/f") == nil)
        #expect(linked("# T\nread docs", selecting: "docs", paste: "https://") == nil)
        // Code, math, an address, link brackets, several lines, only spaces.
        #expect(linked("# T\nrun `make all` now", selecting: "make", paste: "https://x.dev") == nil)
        #expect(linked("# T\n```\nmake\n```", selecting: "make", paste: "https://x.dev") == nil)
        #expect(linked("# T\nsee [old](https://a.b) here", selecting: "old", paste: "https://x.dev") == nil)
        #expect(linked("# T\none\ntwo", selecting: "one\ntwo", paste: "https://x.dev") == nil)
        #expect(linked("# T\na   b", selecting: "   ", paste: "https://x.dev") == nil)
        // Nothing selected.
        let doc = MarkdownDocument("# T\nx")
        #expect(SmartPaste.linkOverSelection("https://x.dev", text: "# T\nx", document: doc, selection: 4..<4) == nil)
    }
}
