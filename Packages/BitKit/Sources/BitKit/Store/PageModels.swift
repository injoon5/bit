import Foundation
import GRDB

/// PLAN §2. One kind of thing (a page); `kind` only changes defaults.
public enum PageKind: String, Codable, Sendable, CaseIterable {
    case note
    /// One page per day; id derived from the date (UUIDv5), see `DailyNotes`.
    case daily
    /// M4: a page whose children share a schema.
    case collection
    /// The editable daily template (D17), or a collection's row template
    /// (M6-4, its parent the collection). Never shown in the tree.
    case template
    /// A saved search (M6-8): its title is the name, `query` the search.
    /// Top level, kept out of the Pages tree.
    case search

    /// The SF Symbol used when the page has no icon of its own (Q-P).
    public var defaultSymbol: String {
        switch self {
        case .note: "doc.text"
        case .daily: "calendar"
        case .collection: "square.grid.2x2"
        case .template: "doc.badge.gearshape"
        case .search: "magnifyingglass"
        }
    }
}

/// System colors a page icon can take (Q-P). The apps map these to
/// `NSColor.systemRed` / `UIColor.systemRed` …, so light/dark and Increase
/// Contrast come for free. `nil` on a page means the default sidebar tint.
public enum IconColor: String, Codable, Sendable, CaseIterable {
    case red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown, gray
}

/// The curated symbol list for the icon picker (Q-P). Neither SDK has a
/// symbol picker, so the list is small on purpose.
public enum PageSymbols {
    public static let curated: [String] = [
        "doc.text", "note.text", "book.closed", "books.vertical", "bookmark", "text.book.closed",
        "folder", "tray", "archivebox", "list.bullet", "checklist", "square.grid.2x2",
        "lightbulb", "star", "heart", "flag", "tag", "pin",
        "hammer", "wrench.and.screwdriver", "paintbrush", "pencil.and.ruler", "chevron.left.forwardslash.chevron.right", "terminal",
        "briefcase", "building.2", "house", "cart", "creditcard", "chart.bar",
        "airplane", "car", "tram", "map", "globe.asia.australia", "mountain.2",
        "fork.knife", "cup.and.saucer", "leaf", "pawprint", "figure.run", "dumbbell",
        "music.note", "headphones", "film", "camera", "gamecontroller", "graduationcap",
        "person", "person.2", "bubble.left", "envelope", "phone", "calendar",
    ]
}

/// A page row. `title` is derived from the first line of `body` and cached.
public struct Page: Codable, Sendable, Hashable, Identifiable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "page"

    public var id: String
    public var parentId: String?
    public var sortKey: String
    public var kind: PageKind
    public var body: String
    public var title: String
    public var icon: String?
    public var iconColor: String?
    /// Per-page "Aa" settings (PLAN §1). `nil` = the default.
    public var font: String?
    public var width: String?
    /// The print template this page uses (`PrintTemplate.rawValue`), nil = the default for its kind (M3).
    public var printTemplate: String?
    public var pinned: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var trashedAt: Date?
    /// `2026-11-29` for daily pages.
    public var dailyDate: String?
    /// Per-field HLCs (`HLC.description`), for per-field LWW in M2.
    public var clocks: [String: String]
    /// The last body both sides agreed on: the base of the 3-way merge (M2).
    public var syncedBody: String?
    /// Properties (M4): synced per key as `props.<key>` (each key its own clock).
    public var props: [String: PropValue] = [:]
    /// A collection's columns and views (M4; synced as whole fields).
    public var schema: [PropDef]? = nil
    public var views: [CollectionView]? = nil
    /// The share link (`ShareSetting.field`), nil = off (M4).
    public var share: String? = nil
    /// A loose page's property keys in the order you dragged them (3-2);
    /// nil = name order. Synced as one field.
    public var propOrder: [String]? = nil
    /// A saved search's query (M6-8), in the search's own syntax (words, `#tags`).
    public var query: String? = nil
    /// The clock of `syncedBody` (M9): it only moves forward, so it is the
    /// body the server's snapshot has (per-field LWW), whatever order acks
    /// and remote ops come in.
    public var syncedClock: String? = nil
    /// The lineage of `body` (M9-c, `BodyLineage`): the newest version of
    /// each device's body it was made from. nil: unknown (made before M9-c).
    public var bodyVV: [String: String]? = nil

    public var displayTitle: String { title.isEmpty ? PageText.untitled : title }
    public var symbol: String { icon ?? kind.defaultSymbol }
}

extension Page {
    /// A new page: what isn't given starts empty (`Store.commit` stamps the clocks).
    init(id: String, parentId: String? = nil, sortKey: String, kind: PageKind, body: String = "", createdAt: Date,
         dailyDate: String? = nil) {
        self.init(id: id, parentId: parentId, sortKey: sortKey, kind: kind, body: body, title: PageText.title(fromBody: body),
                  icon: nil, iconColor: nil, font: nil, width: nil, printTemplate: nil, pinned: false, createdAt: createdAt,
                  updatedAt: createdAt, trashedAt: nil, dailyDate: dailyDate, clocks: [:], syncedBody: nil)
    }

    /// A local body edit: stored as NFC with the title line as a heading
    /// (M2-31, Q14), the title derived from it, `updatedAt` moved. False
    /// (nothing changed) when that is the body already.
    @discardableResult
    mutating func setBody(_ text: String, now: Date) -> Bool {
        let normalized = PageText.normalizedBody(text)
        guard normalized != body else { return false }
        body = normalized
        title = PageText.title(fromBody: normalized)
        updatedAt = now
        return true
    }
}

/// What lists and the tree need: no body.
public struct PageSummary: Codable, Sendable, Hashable, Identifiable, FetchableRecord {
    public var id: String
    public var parentId: String?
    public var sortKey: String
    public var kind: PageKind
    public var title: String
    public var icon: String?
    public var iconColor: String?
    public var pinned: Bool
    public var dailyDate: String?

    public var displayTitle: String { title.isEmpty ? PageText.untitled : title }
    public var symbol: String { icon ?? kind.defaultSymbol }

    static let columns = "id, parentId, sortKey, kind, title, icon, iconColor, pinned, dailyDate"
}

extension PageSummary {
    init(_ page: Page) {
        self.init(id: page.id, parentId: page.parentId, sortKey: page.sortKey, kind: page.kind, title: page.title,
                  icon: page.icon, iconColor: page.iconColor, pinned: page.pinned, dailyDate: page.dailyDate)
    }
}

/// A recently edited page with a short plain-text preview (iPhone Recent cards).
public struct RecentPage: Sendable, Hashable, Identifiable {
    public var summary: PageSummary
    public var preview: String
    public var updatedAt: Date
    public var id: String { summary.id }
}

/// A page that links to another page (or mentions a date).
public struct Backlink: Sendable, Hashable, Identifiable {
    public var source: PageSummary
    /// The linking line, as plain text; for a link from a property (M6-5), the property's name.
    public var context: String
    /// The line in the source's body; negative for a property's link.
    public var line: Int
    public var id: String { "\(source.id):\(line)" }
    /// The name of the page-link property that links here (M6-5), nil for a link in the text.
    public var property: String? { line < 0 ? context : nil }
}

/// A task line, indexed from page bodies (PLAN §3: `- [ ] text @date`).
public struct TaskItem: Sendable, Hashable, Identifiable {
    public var page: PageSummary
    /// 0-based line number in the page body.
    public var line: Int
    public var text: String
    public var due: String?
    public var checked: Bool
    /// For a collection row (`line == -1`): its collection's title.
    public var collection: String? = nil
    /// A repeating task's rule (5-4), e.g. "every week".
    public var repeats: String? = nil
    public var isRow: Bool { line < 0 }
    public var id: String { "\(page.id):\(line)" }
}

/// A search hit for quick open.
public struct SearchResult: Sendable, Hashable, Identifiable {
    public var summary: PageSummary
    /// Plain text around the first match in the body, or empty for title-only hits.
    public var snippet: String
    public var titleMatch: Bool
    public var id: String { summary.id }

    public init(summary: PageSummary, snippet: String, titleMatch: Bool) {
        self.summary = summary
        self.snippet = snippet
        self.titleMatch = titleMatch
    }
}

/// A trashed page (top of a trashed subtree).
public struct TrashedPage: Sendable, Hashable, Identifiable {
    public var summary: PageSummary
    public var trashedAt: Date
    public var id: String { summary.id }
}
