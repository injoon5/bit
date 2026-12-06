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

    /// Print and share pages leave as text what the parser leaves as text: dollar amounts,
    /// `$$` indented four spaces or more (like a fence), and near misses of `![name](src)`.
    @Test(arguments: [
        ("# Prices\nPrices like $5 and $10 stay text, $x$ is math.",
         "Prices like \\$5 and \\$10 stay text, $x$ is math.\n\n",
         "<p>Prices like $5 and $10 stay text, <span class=\"math\" role=\"math\" aria-label=\"x\"><svg>x</svg></span> is math.</p>\n"),
        ("# Math\n    $$\n    x^2\n    $$\n    $$y$$\n$$z$$",
         "    \\$\\$\n\n    x^2\n\n    \\$\\$\n\n    \\$\\$y\\$\\$\n\n$ z $\n\n",
         "<p>    $$</p>\n<p>    x^2</p>\n<p>    $$</p>\n<p>    $$y$$</p>\n<div class=\"math display\" role=\"math\" aria-label=\"z\"><svg>z</svg></div>\n"),
        ("# Images\n![x](a b)\n![y]()\n    ![z](img.png)\n![w](ok.png)",
         "!\\[x\\](a b)\n\n!\\[y\\]()\n\n    !\\[z\\](img.png)\n\n#bit-image(\"img/ok.png\", alt: \"w\")\n\n",
         "<p>![x](a b)</p>\n<p>![y]()</p>\n<p>    ![z](img.png)</p>\n<figure><img src=\"/b/ok.png\" alt=\"w\" loading=\"lazy\"></figure>\n"),
    ])
    func textTheParserLeavesStaysText(markdown: String, typst expectedTypst: String, html expectedHTML: String) {
        #expect(typst(markdown) == expectedTypst)
        #expect(html(markdown) == expectedHTML)
    }

    static func collection(_ schema: [PropDef]) -> CollectionSnapshot {
        var page = Page(id: "c1", parentId: nil, sortKey: "a", kind: .collection, body: "# Shelf\n", title: "Shelf", icon: nil, iconColor: nil,
                        font: nil, width: nil, printTemplate: nil, pinned: false, createdAt: Date(timeIntervalSince1970: 0),
                        updatedAt: Date(timeIntervalSince1970: 0), trashedAt: nil, dailyDate: nil, clocks: [:], syncedBody: nil)
        page.schema = schema
        return CollectionSnapshot(page: page, rows: [])
    }

    /// A share page shows a view's columns in schema order, as the apps do, even after Hide then
    /// Show put a key last in `visible`; and shows a collection only where the editor does:
    /// exactly three backticks, closed within 3 lines.
    @Test func shareCollectionsFollowTheEditor() {
        let schema = ["A", "B", "C"].map { PropDef(key: "k" + $0, name: $0, type: .text) }
        let view = CollectionView(id: "v", kind: .table, visible: ["kC", "kA"])
        #expect(HTMLRenderer.collectionHTML(Self.collection(schema), view: view).contains("<th>Name</th><th>A</th><th>C</th></tr>"))

        let snap = Self.collection([])
        func html(_ fence: String) -> String {
            let out = HTMLRenderer.render("# Embeds\n" + fence, options: .init(collection: { $0 == "c1" ? snap : nil })).html
            return String(out[out.range(of: "</h1>\n")!.upperBound..<out.range(of: "</article>")!.lowerBound])
        }
        #expect(html("```bit-view collection=p:c1\n```").hasPrefix("<div class=\"collection"))
        #expect(html("  ```bit-view collection=p:c1\na\nb\n```").hasPrefix("<div class=\"collection"))
        #expect(html("~~~bit-view collection=p:c1\n~~~").hasPrefix("<pre><code"))
        #expect(html("````bit-view collection=p:c1\n````").hasPrefix("<pre><code"))
        #expect(html("```bit-view collection=p:c1\na\nb\nc\n```").hasPrefix("<pre><code"))
        #expect(html("```bit-view\n```") == "<pre><code class=\"language-bit-view\"></code></pre>\n")
    }

    /// Share pages decide image or file by the blob's type, not its name: a pasted PDF (no
    /// name) links as a download and is copied into the share; a photo shows its JPEG copy;
    /// an attachment the share can't serve stays a plain name and isn't copied.
    @Test func shareAttachmentsByBlobType() {
        let pdf = String(repeating: "a", count: 64), heic = String(repeating: "b", count: 64), big = String(repeating: "c", count: 64)
        var o = HTMLRenderer.Options()
        o.attachment = { src in
            switch BlobRef.sha(of: src) {
            case pdf: .init(url: "/s/x/b/\(pdf)", sha: pdf, isImage: false)
            case heic: .init(url: "/s/x/b/jpeg", sha: "jpeg", isImage: true)
            default: nil
            }
        }
        let out = HTMLRenderer.render("# T\n![](blob:\(pdf))\n![IMG.HEIC](blob:\(heic))\n![big.mov](blob:\(big))\n", options: o)
        #expect(out.html.contains("<a class=\"file\" href=\"/s/x/b/\(pdf)\" download=\"File\">File</a>"))
        #expect(out.html.contains("<img src=\"/s/x/b/jpeg\" alt=\"IMG.HEIC\""))
        #expect(out.html.contains("<span class=\"file\">big.mov</span>"))
        #expect(out.blobs == [pdf, "jpeg"])
    }
}
