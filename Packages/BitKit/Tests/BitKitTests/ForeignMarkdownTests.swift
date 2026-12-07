import Foundation
import Testing
@testable import BitKit

/// Markdown from elsewhere, as the Mac's viewer shows it (`ForeignMarkdown`).
@Suite struct ForeignMarkdownTests {

    private let file = URL(fileURLWithPath: "/tmp/docs/README.md")

    private func bit(_ s: String) -> String { ForeignMarkdown.bitText(s, file: file) }

    /// Soft-wrapped paragraphs, items and quotes are one line each; a hard break keeps its line.
    @Test func joinsWrappedLines() {
        #expect(bit("# T\n\nOne\ntwo\nthree.\n\nNext") == "# T\n\nOne two three.\n\nNext")
        #expect(bit("- an item\n  that wraps\n- second") == "- an item that wraps\n- second")
        #expect(bit("> a quote\n> that wraps") == "> a quote that wraps")
        #expect(bit("line one  \nline two\\\nline three") == "line one\nline two\nline three")
    }

    /// Setext headings, indented code, `* * *` rules and nested lists in bit's form.
    @Test func blocks() {
        #expect(bit("Title\n=====\n\nPart\n----") == "# Title\n\n## Part")
        #expect(bit("Text\n\n    let x = 1\n    let y = 2\n\nAfter") == "Text\n\n```\nlet x = 1\nlet y = 2\n```\n\nAfter")
        #expect(bit("a\n\n* * *") == "a\n\n---")
        #expect(bit("1) one\n   - nested\n       - deeper\n2) two") == "1. one\n  - nested\n    - deeper\n2. two")
        // Code is left alone, wrapping and all.
        #expect(bit("```swift\nlet a = [x](y)\nlet b\n```") == "```swift\nlet a = [x](y)\nlet b\n```")
        // A table without outer pipes gets them.
        #expect(bit("a | b\n--|--\n1 | 2") == "| a | b |\n| --|-- |\n| 1 | 2 |")
    }

    /// Relative links and images resolve against the file; anchors point at it; references inline.
    @Test func linksAndImages() {
        #expect(bit("See [the guide](guide/Start%20Here.md#setup).") == "See [the guide](file:///tmp/docs/guide/Start%20Here.md#setup).")
        #expect(bit("[Top](#intro)") == "[Top](file:///tmp/docs/README.md#intro)")
        #expect(bit("[web](https://example.com/a(b)) and [mail](mailto:a@b.c)") == "[web](https://example.com/a(b)) and [mail](mailto:a@b.c)")
        #expect(bit("![Shot](img/a (1).png)") == "![Shot](img/a (1).png)")
        #expect(bit("![Shot](img/shot.png \"Title\")") == "![Shot](file:///tmp/docs/img/shot.png)")
        #expect(bit("Read [the docs][d].\n\n[d]: https://d.example \"Docs\"") == "Read [the docs](https://d.example).")
        #expect(bit("<https://x.example>") == "[https://x.example](https://x.example)")
        // Remote images become links: the viewer makes no requests.
        #expect(bit("[![CI](https://ci.example/badge.svg)](https://ci.example) ![](https://x.example/logo.png)")
                == "[CI](https://ci.example)\n[logo](https://x.example/logo.png)")
        // Images keep their own lines, so bit draws them.
        #expect(bit("Intro text\n![a](a.png)") == "Intro text\n![a](file:///tmp/docs/a.png)")
    }

    /// Raw HTML as markdown; layout tags and comments go; code spans keep theirs.
    @Test func html() {
        #expect(bit("<p align=\"center\">\n  <img src=\"logo.png\" alt=\"Logo\" width=\"120\">\n</p>") == "![Logo|120](file:///tmp/docs/logo.png)")
        #expect(bit("<h2 align=\"center\">Hello</h2>") == "## Hello")
        #expect(bit("Press <kbd>⌘</kbd> and <b>go</b>.<br>Then &amp; now") == "Press `⌘` and **go**.\nThen & now")
        #expect(bit("Keep `<div>` and Array<Int>") == "Keep `<div>` and Array<Int>")
        #expect(bit("<kbd>⌘</kbd><kbd>R</kbd> or <kbd>Ctrl</kbd>+<kbd>R</kbd>") == "`⌘R` or `Ctrl+R`")
        #expect(bit("a <!-- hidden --> b\n<!--\nmany\n-->\nc") == "a  b c")
        #expect(bit("<a href=\"https://x.example\">site</a>") == "[site](https://x.example)")
    }

    /// Front matter stays for `FrontMatter.page`; file links come out of print text.
    @Test func frontMatterAndPrint() {
        #expect(bit("---\ntitle: T\n---\nBody\ntext") == "---\ntitle: T\n---\nBody text")
        #expect(ForeignMarkdown.withoutFileLinks("[a](file:///x.md) [b](https://b.c) ![i](file:///i.png)") == "a [b](https://b.c) ![i](file:///i.png)")
    }

    /// Cases the audit found: each once broke the reading view.
    @Test func auditCases() {
        // `<!--` in a code span opens no comment.
        #expect(bit("Write `<!--` to open one.\n\nImportant.\n\n# Heading") == "Write `<!--` to open one.\n\nImportant.\n\n# Heading")
        // Entities decode once: escaped tags stay text.
        #expect(bit("Use &lt;br&gt; to break, &lt;b&gt;x&lt;/b&gt; and AT&amp;amp;T") == "Use <br> to break, <b>x</b> and AT&amp;T")
        // A fence in a quote keeps its lines.
        #expect(bit("> ```\n> let a = 1\n> let b = 2\n> ```\n> after") == "> ```\n> let a = 1\n> let b = 2\n> ```\n> after")
        // Only an ordered list from 1 interrupts a paragraph.
        #expect(bit("The year was\n1986. A good year.") == "The year was 1986. A good year.")
        #expect(bit("Steps:\n1. one") == "Steps:\n1. one")
        // A leading rule and text aren't front matter.
        #expect(bit("---\nIntro text here\n---\n\nBody") == "***\n## Intro text here\n\nBody")
    }

    /// Long text with no blank lines joins in linear time (it was quadratic: 4,000 lines took 19 s).
    @Test func longParagraphIsFast() {
        let text = Array(repeating: "a line of text that wraps without a break", count: 20_000).joined(separator: "\n")
        let start = Date()
        _ = bit(text)
        _ = bit(String(repeating: "<a href=x>", count: 4_000))
        #expect(Date().timeIntervalSince(start) < 2)
    }
}
