import Foundation
import Testing
@testable import BitKit

/// Share pages (M4): the HTML renderer on the sample pages. Structure, not
/// pixels: every element the print templates handle comes out as its HTML
/// counterpart, text is escaped, images go through the share's own URLs.
struct HTMLRendererTests {

    private func count(_ s: String, _ needle: String) -> Int { s.components(separatedBy: needle).count - 1 }

    @Test func samplePagesHaveThePrintStructure() throws {
        let png = "blob:" + String(repeating: "ab", count: 32)
        let page = SampleDocuments.printEnglish + "\n![photo](\(png))\n![second](\(png))\n<script>alert(1)</script>\n"
        let options = HTMLRenderer.Options(
            properties: [("Status", .select("Draft")), ("Due", .date("2026-12-03"))],
            math: { latex, display in "<svg data-latex=\"\(display ? "D" : "I")\"></svg>" },
            image: { $0.hasPrefix("blob:") ? "/s/slug/b/\($0.dropFirst(5))" : nil })
        let (html, blobs) = HTMLRenderer.render(page, options: options)

        #expect(html.contains("<h1 class=\"title\">On writing slowly</h1>"))
        #expect(html.contains("<title>On writing slowly</title>"))
        #expect(html.contains("<meta name=\"robots\" content=\"noindex, nofollow\">"))
        #expect(html.contains("<dt>Status</dt><dd><span class=\"pill\">Draft</span></dd>"))
        #expect(count(html, "<h2>") == 3)
        #expect(html.contains("<aside class=\"callout note\"><p class=\"callout-title\">Rule of thumb</p>"))
        // Nested list: an inner <ul> inside the outer one.
        #expect(html.range(of: #"<ul>\n<li>Notion: calm layout, nested pages</li>\n<li>Obsidian.*</li>\n<li>Things 3: sync you never think about<ul>\n<li>per-field merges, no conflict dialogs</li>\n</ul>\n</li>\n</ul>"#, options: .regularExpression) != nil)
        #expect(count(html, "<li class=\"task") == 3 && html.contains("<li class=\"task done\">"))
        #expect(html.contains("<th class=\"r\">Notes</th>") && count(html, "<tr>") == 4)
        #expect(html.contains("<code class=\"language-swift\">let quiet = notes.filter { $0.isQuiet }</code>"))
        #expect(count(html, "data-latex=\"I\"") == 2 && count(html, "data-latex=\"D\"") == 1)
        #expect(html.contains("<mark>the plan</mark>"))
        #expect(html.contains("<a href=\"https://bit.ij5.dev\""))
        #expect(html.contains("<time datetime=\"2026-11-29\">"))
        #expect(html.contains("<span class=\"pagelink\">Craft, and the cost of whimsy</span>"))
        #expect(html.contains("href=\"#fn-1\"") && html.contains("<li id=\"fn-1\">Craft is lovely."))
        #expect(!html.contains("[^1]:"))
        #expect(html.contains("<div class=\"gallery\"><figure><img src=\"/s/slug/b/\(png.dropFirst(5))\""))
        #expect(blobs == [String(png.dropFirst(5)), String(png.dropFirst(5))])
        // Raw HTML in a page is text, never markup.
        #expect(!html.contains("<script>") && html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(!html.contains("|p:x"))
    }

    @Test func koreanPageAndCollections() throws {
        let (html, _) = HTMLRenderer.render(SampleDocuments.printKorean)
        #expect(html.contains("<html lang=\"ko\">"))
        #expect(html.contains("<aside class=\"callout abstract\"><p class=\"callout-title\">요약</p>"))
        #expect(html.contains("<ol>\n<li>이동 기록과 사진을"))
        #expect(html.contains("<h3>조사 방법</h3>"))
        // Without a math renderer, the LaTeX shows as code (never lost).
        #expect(html.contains("<code class=\"math\">\\bar{L}"))

        // A bit-view block shows the collection's rows under its view.
        let status = PropDef(key: "ks", name: "Status", type: .select, options: ["Todo", "Done"])
        var page = Page(id: "c1", parentId: nil, sortKey: "a", kind: .collection, body: "# Books\n", title: "Books", icon: nil, iconColor: nil,
                        font: nil, width: nil, printTemplate: nil, pinned: false, createdAt: Date(), updatedAt: Date(), trashedAt: nil,
                        dailyDate: nil, clocks: [:], syncedBody: nil)
        page.schema = [status]
        page.views = [CollectionView(id: "v1", kind: .table, sort: .init(key: "ks", descending: false))]
        let rows = [CollectionRow(id: "r1", title: "Piranesi", props: ["ks": .select("Done")], sortKey: "a"),
                    CollectionRow(id: "r2", title: "<b>Middlemarch</b>", props: ["ks": .select("Todo")], sortKey: "b")]
        let snap = CollectionSnapshot(page: page, rows: rows)
        let (embed, _) = HTMLRenderer.render("# Shelf\n```bit-view collection=p:c1 view=v1\n```\n", options: .init(collection: { $0 == "c1" ? snap : nil }))
        #expect(embed.contains("<th>Status</th>"))
        let todo = try #require(embed.range(of: "&lt;b&gt;Middlemarch&lt;/b&gt;")), done = try #require(embed.range(of: "Piranesi"))
        #expect(todo.lowerBound < done.lowerBound)       // sorted by the option order
        #expect(!embed.contains("<pre>"))
    }
}
