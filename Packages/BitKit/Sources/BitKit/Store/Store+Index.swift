import Foundation
import GRDB

// The link and search index: what a page write keeps in step.

extension Store {
    static func reindex(_ page: Page, db: Database) throws {
        // Korean search forms (delete + insert, so the FTS triggers see both).
        if let rowid = try Int64.fetchOne(db, sql: "SELECT rowid FROM page WHERE id = ?", arguments: [page.id]) {
            let forms = PageText.searchForms(page.body)
            try db.execute(sql: "DELETE FROM page_search WHERE rowid = ?", arguments: [rowid])
            try db.execute(sql: "INSERT INTO page_search(rowid, noSpace, choseong) VALUES (?, ?, ?)",
                           arguments: [rowid, forms.noSpace, forms.choseong])
        }
        try db.execute(sql: "DELETE FROM task WHERE pageId = ?", arguments: [page.id])
        let (links, tasks) = PageText.index(page.body)
        try writeLinks(page, bodyLinks: links, db: db)
        for t in tasks {
            try db.execute(sql: "INSERT INTO task(pageId, line, text, due, checked, repeats) VALUES (?, ?, ?, ?, ?, ?)",
                           arguments: [page.id, t.line, t.text, t.due, t.checked, t.repeats])
        }
    }

    /// What a saved change needs indexed again: a new body everything; new
    /// properties the links they make (page links, Tags); a
    /// collection's renamed or retyped link or Tags column its rows' links.
    static func reindexAfterChange(_ page: Page, old: Page?, db: Database) throws {
        if old?.body != page.body {
            try reindex(page, db: db)
        } else if let old, old.props != page.props, mayLink(old.props) || mayLink(page.props) {
            try reindexLinks(page, db: db)
        }
        if page.kind == .collection, let old, linkColumns(old.schema) != linkColumns(page.schema) {
            for row in try Page.fetchAll(db, sql: "SELECT * FROM page WHERE parentId = ? AND props != '{}'", arguments: [page.id]) {
                try reindexLinks(row, db: db)
            }
        }
    }

    /// The link index of one page (body and properties), without the rest.
    static func reindexLinks(_ page: Page, db: Database) throws {
        try writeLinks(page, bodyLinks: PageText.index(page.body).links, db: db)
    }

    private static func writeLinks(_ page: Page, bodyLinks: [PageText.LinkRef], db: Database) throws {
        try db.execute(sql: "DELETE FROM link WHERE sourceId = ?", arguments: [page.id])
        var schema: [PropDef]?
        if !page.props.isEmpty, let parent = page.parentId,
           let row = try Row.fetchOne(db, sql: "SELECT kind, schema FROM page WHERE id = ?", arguments: [parent]),
           row["kind"] as String? == PageKind.collection.rawValue {
            schema = (row["schema"] as String?).flatMap { try? JSONDecoder().decode([PropDef].self, from: Data($0.utf8)) } ?? []
        }
        for l in bodyLinks + propertyLinks(page.props, schema: schema) {
            try db.execute(sql: "INSERT INTO link(sourceId, target, kind, line, context) VALUES (?, ?, ?, ?, ?)",
                           arguments: [page.id, l.target, l.kind.rawValue, l.line, l.context])
        }
    }

    /// Links a page's properties make: each page a page-link property points
    /// to (kind `page`, a negative line, the property's name as context, so
    /// backlinks can say which), and each Tags value (kind `tag`). `schema`:
    /// a row's columns (values read as their type, named by them).
    static func propertyLinks(_ props: [String: PropValue], schema: [PropDef]?) -> [PageText.LinkRef] {
        var out: [PageText.LinkRef] = []
        var line = -1
        let defs = schema.map { Dictionary($0.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) }
        for (key, stored) in props.sorted(by: { $0.key < $1.key }) {
            let def = defs?[key]
            if defs != nil && def == nil { continue }     // a value the schema doesn't show
            let name = def?.name ?? key
            let v = def.map { stored.coerced(to: $0.type) } ?? stored
            if v.type == .page {
                var seen = Set<String>()
                for ref in v.pageRefs where seen.insert(ref.id).inserted {
                    out.append(.init(target: ref.id, kind: .page, line: line, context: name))
                }
                line -= 1
            } else if PageTags.isTagsProperty(name) {
                var seen = Set<String>()
                for t in PageTags.values(v) where seen.insert(t.lowercased()).inserted {
                    out.append(.init(target: t.lowercased(), kind: .tag, line: -1, context: t))
                }
            }
        }
        return out
    }

    /// Properties that may make links (a page link, a multi-select that may be Tags).
    private static func mayLink(_ props: [String: PropValue]) -> Bool {
        props.contains { $0.value.type == .page || $0.value.type == .multiSelect || PageTags.isTagsProperty($0.key) }
    }

    /// A schema's columns that make links, as what matters for the index.
    private static func linkColumns(_ schema: [PropDef]?) -> [String] {
        (schema ?? []).filter { $0.type == .page || PageTags.isTagsProperty($0.name) }.map { "\($0.key)\u{0}\($0.name)\u{0}\($0.type.rawValue)" }
    }
}
