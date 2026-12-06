import Foundation
import GRDB

extension Store {
    // MARK: - Tree

    struct SiblingKey: Sendable { let id: String; let key: String }

    static func siblingKeys(parentId: String?, excluding: String?, db: Database) throws -> [SiblingKey] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, sortKey FROM page WHERE parentId IS ? AND trashedAt IS NULL
              AND kind IN ('note', 'collection') AND id IS NOT ? ORDER BY sortKey, id
            """, arguments: [parentId, excluding])
        return rows.map { SiblingKey(id: $0["id"], key: $0["sortKey"]) }
    }

    /// Moves a page under `parentId` (nil = top level) at `index` among its new siblings.
    public func move(_ id: String, toParent parentId: String?, index: Int) async throws {
        try await modify(id) { page, tx in
            // No cycles: the new parent can't be the page or one of its descendants.
            if let parentId {
                let descendants = try Self.subtree(id, db: tx.db)
                if descendants.contains(parentId) { throw StoreError.invalidMove }
            }
            let siblings = try Self.siblingKeys(parentId: parentId, excluding: id, db: tx.db)
            let i = max(0, min(index, siblings.count))
            var lower = i > 0 ? siblings[i - 1].key : nil
            var upper = i < siblings.count ? siblings[i].key : nil
            if let l = lower, let u = upper, l >= u {
                // Equal keys (two offline creates): fall back to appending after the lower one.
                upper = nil
                lower = siblings.last?.key
            }
            try Self.moveProps(&page, toParent: parentId, db: tx.db)
            page.parentId = parentId
            page.sortKey = FractionalIndex.between(lower, upper)
        }
    }

    /// Properties follow a move (your OK): a row keys its values by its
    /// collection's columns, a loose page by name. Out of a collection,
    /// column keys become names; into one, names become its columns.
    static func moveProps(_ page: inout Page, toParent parentId: String?, db: Database) throws {
        guard page.parentId != parentId else { return }
        func schema(_ pid: String?) throws -> [PropDef]? {
            guard let pid, let p = try Page.fetchOne(db, key: pid), p.kind == .collection else { return nil }
            return p.schema ?? []
        }
        let old = try schema(page.parentId)
        let new = try schema(parentId)
        page.props = rekey(page.props, from: old, to: new)
        // Out of a collection: the columns' order becomes the page's own.
        if let old, new == nil {
            let names = old.map(\.name).filter { page.props[$0] != nil }
            page.propOrder = names.isEmpty ? nil : names
        }
    }

    /// Property keys when a page leaves one collection and/or joins another.
    static func rekey(_ props: [String: PropValue], from old: [PropDef]?, to new: [PropDef]?) -> [String: PropValue] {
        var props = props
        for def in old ?? [] {
            guard let v = props.removeValue(forKey: def.key) else { continue }
            if props[def.name] == nil { props[def.name] = v.coerced(to: def.type) }
        }
        for def in new ?? [] where props[def.key] == nil {
            guard let k = props.keys.first(where: { $0.caseInsensitiveCompare(def.name) == .orderedSame }) else { continue }
            props[def.key] = props.removeValue(forKey: k)!.coerced(to: def.type)
        }
        return props
    }

    /// A sort key after every live top-level page.
    static func endOfTopLevel(excluding id: String?, db: Database) throws -> String {
        FractionalIndex.between(try siblingKeys(parentId: nil, excluding: id, db: db).last?.key, nil)
    }

    /// The page and all its descendants (ids), trashed or not. (`UNION`: it ends even if moves
    /// made on two devices at once left a loop, which sync breaks.)
    static func subtree(_ id: String, db: Database) throws -> [String] {
        try String.fetchAll(db, sql: """
            WITH RECURSIVE t(id) AS (SELECT ? UNION SELECT page.id FROM page JOIN t ON page.parentId = t.id)
            SELECT id FROM t
            """, arguments: [id])
    }

    /// Moves a page and its children to the Trash (30 days). The whole
    /// subtree gets the same `trashedAt`, so Restore brings back exactly it.
    public func trash(_ id: String) async throws {
        try await write { tx in
            let stamp = tx.now
            for pid in try Self.subtree(id, db: tx.db) {
                let old = try Self.fetch(pid, tx.db)
                guard old.trashedAt == nil else { continue }
                var page = old
                page.trashedAt = stamp
                try Self.commit(&page, old: old, tx: tx)
            }
        }
    }

    public func restore(_ id: String) async throws {
        try await write { tx in
            let top = try Self.fetch(id, tx.db)
            guard let stamp = top.trashedAt else { return }
            for pid in try Self.subtree(id, db: tx.db) {
                let old = try Self.fetch(pid, tx.db)
                guard let t = old.trashedAt, abs(t.timeIntervalSince(stamp)) < 0.001 else { continue }
                var page = old
                page.trashedAt = nil
                // A parent that is still in the Trash: come back at the top level.
                if pid == id, let parent = page.parentId,
                   try Page.fetchOne(tx.db, key: parent).map({ $0.trashedAt != nil }) ?? true {
                    page.parentId = nil
                    page.sortKey = try Self.endOfTopLevel(excluding: id, db: tx.db)
                }
                try Self.commit(&page, old: old, tx: tx)
            }
        }
    }

    /// Deletes a trashed subtree for good. The op is a tombstone (`deleted: true`).
    public func deleteForever(_ id: String) async throws {
        try await write { tx in
            for pid in try Self.subtree(id, db: tx.db) {
                try Self.deletePageRows(pid, db: tx.db)
                try Self.enqueue(entity: "page", id: pid, fields: ["deleted": .bool(true)], tx: tx)
                try Self.setTombstone(pid, hlc: tx.hlc.description, db: tx.db)
            }
        }
    }

    /// A page and what is derived from it or kept for it (links, tasks, revisions).
    static func deletePageRows(_ id: String, db: Database) throws {
        for sql in ["DELETE FROM page WHERE id = ?", "DELETE FROM link WHERE sourceId = ?", "DELETE FROM task WHERE pageId = ?",
                    // Synced versions stay (hidden), as on the server: every device keeps the same set,
                    // and today's note made again after a delete has them, as a new device would.
                    "DELETE FROM revision WHERE pageId = ? AND uid IS NULL", "DELETE FROM body_history WHERE pageId = ?",
                    "DELETE FROM peer_body WHERE pageId = ?"] {
            try db.execute(sql: sql, arguments: [id])
        }
    }

    /// A field kept out of sight under a tombstone: its value and clock.
    struct HiddenField: Codable, Sendable, Equatable {
        var value: JSONValue
        var clock: String
    }

    /// Deleted for good at `hlc`. The delete is a **floor** (the same rule as the
    /// server's): every field older than it is gone; fields newer than it (`hidden`) are kept
    /// out of sight, and a create newer than the delete brings the page back with them.
    static func setTombstone(_ id: String, hlc: String, hidden: [String: HiddenField] = [:], db: Database) throws {
        let json = hidden.isEmpty ? nil : String(decoding: try JSONEncoder().encode(hidden), as: UTF8.self)
        // (Not an upsert: its conflict clause would override the peer trigger's own.)
        try db.execute(sql: "UPDATE tombstone SET hlc = ?, hidden = ? WHERE id = ?", arguments: [hlc, json, id])
        if db.changesCount == 0 {
            try db.execute(sql: "INSERT INTO tombstone(id, hlc, hidden) VALUES (?, ?, ?)", arguments: [id, hlc, json])
        }
    }

    /// The tombstone of `id`: its clock and what it keeps out of sight.
    static func tombstone(_ id: String, db: Database) throws -> (hlc: String, hidden: [String: HiddenField])? {
        guard let row = try Row.fetchOne(db, sql: "SELECT hlc, hidden FROM tombstone WHERE id = ?", arguments: [id]) else { return nil }
        let hidden = (row["hidden"] as String?).flatMap { try? JSONDecoder().decode([String: HiddenField].self, from: Data($0.utf8)) } ?? [:]
        return (row["hlc"], hidden)
    }

    /// Making `page` (a fixed id: today's note, a row template) again after it was deleted for
    /// good: the delete stays its floor, and what the tombstone kept comes back as the server
    /// keeps it (a create carries every field but properties, so those).
    static func reviving(_ page: inout Page, db: Database) throws {
        guard let tomb = try tombstone(page.id, db: db) else { return }
        try db.execute(sql: "DELETE FROM tombstone WHERE id = ?", arguments: [page.id])
        page.clocks["deleted"] = tomb.hlc
        for (key, f) in tomb.hidden where key.hasPrefix(Page.propsPrefix) { page.set(key, f.value) }
    }

    public func purgeTrash(olderThan days: Int) async throws {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let ids = try await pool.read { db in
            try String.fetchAll(db, sql: """
                SELECT id FROM page WHERE trashedAt IS NOT NULL AND trashedAt < ?
                  AND (parentId IS NULL OR parentId NOT IN (SELECT id FROM page WHERE trashedAt IS NOT NULL))
                """, arguments: [cutoff])
        }
        for id in ids { try await deleteForever(id) }
    }
}
