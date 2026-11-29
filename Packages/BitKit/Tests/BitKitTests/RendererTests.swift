import Foundation
import Testing
@testable import BitKit

/// Print and share pages read a line the way the editor's parser does.
struct RendererTests {

    private func typst(_ md: String) -> String {
        let out = TypstRenderer.render(md, options: .init(imagePath: { "img/\($0)" }))
        return String(out[out.range(of: "lang: \"en\", body-font: \"ny\")\n\n")!.upperBound...])
    }

    private func html(_ md: String) -> String {
        let out = HTMLRenderer.render(md, options: .init(math: { latex, _ in "<svg>\(latex)</svg>" }, image: { "/b/\($0)" })).html
        return String(out[out.range(of: "</h1>\n")!.upperBound..<out.range(of: "</article>")!.lowerBound])
    }

    /// Dollar amounts the parser leaves as text (M3-15) stay text in print and on share pages.
    @Test func pricesStayText() {
        let md = "# Prices\nPrices like $5 and $10 stay text, $x$ is math."
        #expect(typst(md) == "Prices like \\$5 and \\$10 stay text, $x$ is math.\n\n")
        #expect(html(md) == "<p>Prices like $5 and $10 stay text, <span class=\"math\" role=\"math\" aria-label=\"x\"><svg>x</svg></span> is math.</p>\n")
    }

    /// `$$` indented four spaces or more is text to the parser (like a fence), so it is text on paper too.
    @Test func indentedDollarsAreText() {
        let md = "# Math\n    $$\n    x^2\n    $$\n    $$y$$\n$$z$$"
        #expect(typst(md) == "    \\$\\$\n\n    x^2\n\n    \\$\\$\n\n    \\$\\$y\\$\\$\n\n$ z $\n\n")
        #expect(html(md) == "<p>    $$</p>\n<p>    x^2</p>\n<p>    $$</p>\n<p>    $$y$$</p>\n<div class=\"math display\" role=\"math\" aria-label=\"z\"><svg>z</svg></div>\n")
    }

    /// Only a line the parser reads as `![name](src)` is an image; near misses print as text.
    @Test func onlyParsedImageLinesAreImages() {
        let md = "# Images\n![x](a b)\n![y]()\n    ![z](img.png)\n![w](ok.png)"
        #expect(typst(md) == "!\\[x\\](a b)\n\n!\\[y\\]()\n\n    !\\[z\\](img.png)\n\n#bit-image(\"img/ok.png\", alt: \"w\")\n\n")
        #expect(html(md) == "<p>![x](a b)</p>\n<p>![y]()</p>\n<p>    ![z](img.png)</p>\n<figure><img src=\"/b/ok.png\" alt=\"w\" loading=\"lazy\"></figure>\n")
    }
}
