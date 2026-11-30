import Foundation

/// The start of a page as a link preview shows it (M7-2): its title, its
/// properties on one line, and its first lines as markdown, which both apps
/// render read-only with the editor's own styler. A heading link starts at
/// its heading.
public struct PageStart: Sendable, Equatable {
    public var title: String
    /// "Status: Reading, Pages: 272", empty without properties.
    public var properties: String
    /// `# Title`, then the first lines of the text (or from the heading on).
    public var markdown: String
    /// Whether the page goes on past what `markdown` holds.
    public var hasMore: Bool

    /// - Parameters:
    ///   - properties: the page's properties in order (name, value); empty values are left out.
    ///   - heading: a heading link's heading; one the page doesn't have starts at the top.
    ///   - maxLines: lines of text after the title (an image counts as four: it's tall).
    public init(body: String, properties: [(name: String, value: PropValue)] = [], heading: String? = nil, maxLines: Int = 12) {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        let lines = doc.lines
        title = lines.isEmpty ? "" : PageText.plain(Array(units[lines[0].range]), lines[0].style).trimmingCharacters(in: .whitespaces)
        self.properties = properties.filter { !$0.value.isEmpty }
            .map { "\($0.name): \($0.value.display(titles: { _ in nil }))" }.joined(separator: ", ")
        var start = 1
        if let heading, let h = PageHeadings.find(heading, in: PageHeadings.list(doc, units)) { start = h.line }
        func text(_ i: Int) -> String { String(decoding: units[lines[i].range], as: UTF16.self) }
        // Tables and collection views are views laid over the text, not text: a preview leaves them out.
        let tables = doc.tableBlocks(in: units).map(\.lines)
        var kept: [String] = []
        var budget = maxLines
        var i = start
        while i < lines.count, budget > 0 {
            if let t = tables.first(where: { $0.contains(i) }) { i = t.upperBound; continue }
            if case .codeFence = lines[i].style.block, let embed = CollectionEmbed.parse(doc, fenceAt: i, in: units) { i = embed.close + 1; continue }
            let block = lines[i].style.block
            if case .blank = block, kept.isEmpty || kept.last?.isEmpty == true { i += 1; continue }
            kept.append(block == .blank ? "" : text(i))
            budget -= block == .image ? 4 : 1
            i += 1
        }
        while kept.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { kept.removeLast() }
        hasMore = i < lines.count && lines[i...].contains { $0.style.block != .blank }
        let head = lines.isEmpty ? "" : "# " + (title.isEmpty ? PageText.untitled : title)
        markdown = ([head] + kept).joined(separator: "\n")
    }
}
