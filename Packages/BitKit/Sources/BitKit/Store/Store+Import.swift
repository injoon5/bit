import Foundation
import GRDB

extension Store {

    /// A page made from a markdown file's text (M6-7): dropped or pasted
    /// `.md` files, File ▸ Import Markdown…, the Files picker. Front matter
    /// becomes properties (`FrontMatter.page`); into a collection (`parentId`
    /// one), names match its columns (any case) and read as their type
    /// (M4-24), names it has no column for are kept, as for a moved row. A
    /// loose page's properties keep the file's order; a name the vault
    /// already uses reads as its type (3-1). `[[Title]]` values resolve by
    /// title or alias. The page goes at the end of `parentId`'s children
    /// (or right after `afterId`).
    @discardableResult
    public func importMarkdown(_ text: String, fileName: String? = nil, parentId: String? = nil, after afterId: String? = nil) async throws -> Page {
        try await write { tx in
            let db = tx.db
            var schema: [PropDef]?
            if let parentId, let parent = try Page.fetchOne(db, key: parentId), parent.kind == .collection { schema = parent.schema ?? [] }
            var types: [String: PropType] = [:]
            if let schema {
                for def in schema { types[def.name] = def.type }
            } else {
                for info in try Self.registry(db) { types[info.name] = info.type }
            }
            let titles = try Self.titleIndex(db)
            let name = fileName.map { ($0 as NSString).deletingPathExtension }
            let imported = FrontMatter.page(from: text, fallbackTitle: name, types: types) { titles[$0.lowercased()] }

            let siblings = try Self.siblingKeys(parentId: parentId, excluding: nil, db: db)
            let key: String
            if let afterId, let i = siblings.firstIndex(where: { $0.id == afterId }) {
                key = FractionalIndex.between(siblings[i].key, i + 1 < siblings.count ? siblings[i + 1].key : nil)
            } else {
                key = FractionalIndex.between(siblings.last?.key, nil)
            }
            var page = Page(id: PageID.make(now: tx.now), parentId: parentId, sortKey: key, kind: .note,
                            body: PageText.normalizedBody(imported.body), createdAt: tx.now)
            var props: [String: PropValue] = [:]
            var order: [String] = []
            for (name, value) in imported.props where props[name] == nil {
                props[name] = value
                order.append(name)
            }
            page.props = Self.rekey(props, from: nil, to: schema)
            if schema == nil, !order.isEmpty { page.propOrder = order }
            page.icon = imported.icon
            page.iconColor = imported.iconColor
            page.font = imported.font
            page.width = imported.width
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// Live pages by title and by alias, in lowercase (the first one wins), for `[[Title]]` values.
    static func titleIndex(_ db: Database) throws -> [String: PageRef] {
        var out: [String: PageRef] = [:]
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, title, props FROM page WHERE trashedAt IS NULL AND kind IN ('note', 'collection', 'daily') AND title != ''
            ORDER BY updatedAt DESC
            """)
        for row in rows {
            let id: String = row["id"], title: String = row["title"]
            if out[title.lowercased()] == nil { out[title.lowercased()] = PageRef(id: id, title: title) }
        }
        for row in rows where (row["props"] as String) != "{}" {
            guard let props = try? JSONDecoder().decode([String: PropValue].self, from: Data((row["props"] as String).utf8)) else { continue }
            for alias in aliases(in: props) where out[alias.lowercased()] == nil {
                out[alias.lowercased()] = PageRef(id: row["id"], title: row["title"])
            }
        }
        return out
    }
}
