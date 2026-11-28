import Foundation
import BitKit

/// Static stand-in for the page tree until M1 brings the store.
nonisolated struct SidebarPage: Hashable, Sendable {
    let id: String
    let title: String
    let symbol: String
    var parentTitle: String? = nil
    var children: [SidebarPage] = []
    var text: (@Sendable () -> String)? = nil

    static func == (a: SidebarPage, b: SidebarPage) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    nonisolated(unsafe) private static var longCache: String?
    static func longText() -> String {
        if let longCache { return longCache }
        let s = SampleDocuments.longDocument()
        longCache = s
        return s
    }

    static let sample = SidebarPage(id: "sample", title: "On writing slowly", symbol: "doc.text",
                                    parentTitle: "Essays", text: { SampleDocuments.editorSample })
    static let long = SidebarPage(id: "long", title: "A very long note", symbol: "doc.text",
                                  parentTitle: "Spikes", text: { SidebarPage.longText() })

    struct Section: Sendable {
        let title: String?
        let pages: [SidebarPage]
    }

    static let sections: [Section] = [
        Section(title: nil, pages: [
            SidebarPage(id: "today", title: "Today", symbol: "sun.max"),
            SidebarPage(id: "journal", title: "Journal", symbol: "calendar"),
        ]),
        Section(title: "Pinned", pages: [
            SidebarPage(id: "reading", title: "Reading list", symbol: "books.vertical"),
            SidebarPage(id: "projects", title: "Projects", symbol: "hammer"),
        ]),
        Section(title: "Pages", pages: [
            SidebarPage(id: "essays", title: "Essays", symbol: "folder", children: [
                sample,
                SidebarPage(id: "native", title: "Why native still matters", symbol: "doc.text"),
            ]),
            SidebarPage(id: "spikes", title: "Spikes", symbol: "folder", children: [long]),
            SidebarPage(id: "tokyo", title: "도쿄 여행", symbol: "airplane"),
        ]),
    ]

    static var all: [SidebarPage] {
        func flatten(_ p: SidebarPage) -> [SidebarPage] { [p] + p.children.flatMap(flatten) }
        return sections.flatMap { $0.pages.flatMap(flatten) }
    }
}
