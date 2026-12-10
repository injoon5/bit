import Foundation
import GRDB

/// The SQLite schema. WAL mode comes with `DatabasePool`.
enum Schema {

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE page (
                    id TEXT PRIMARY KEY NOT NULL,
                    parentId TEXT,
                    sortKey TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    body TEXT NOT NULL,
                    title TEXT NOT NULL,
                    icon TEXT,
                    iconColor TEXT,
                    font TEXT,
                    width TEXT,
                    pinned INTEGER NOT NULL DEFAULT 0,
                    createdAt DATETIME NOT NULL,
                    updatedAt DATETIME NOT NULL,
                    trashedAt DATETIME,
                    dailyDate TEXT UNIQUE,
                    clocks TEXT NOT NULL DEFAULT '{}',
                    syncedBody TEXT
                );
                CREATE INDEX page_parent ON page(parentId, sortKey);
                CREATE INDEX page_updated ON page(updatedAt);

                -- Every local change, in the same transaction as the change.
                -- Sync sends rows in seq order and deletes them on ack. `sentAt` marks
                -- in-flight rows, which are never coalesced again.
                CREATE TABLE outbox (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    opId TEXT NOT NULL UNIQUE,
                    entity TEXT NOT NULL,
                    entityId TEXT NOT NULL,
                    fields TEXT NOT NULL,
                    hlc TEXT NOT NULL,
                    device TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    sentAt DATETIME
                );
                CREATE INDEX outbox_entity ON outbox(entity, entityId);

                CREATE TABLE revision (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    pageId TEXT NOT NULL,
                    body TEXT NOT NULL,
                    at DATETIME NOT NULL,
                    device TEXT NOT NULL,
                    reason TEXT NOT NULL
                );
                CREATE INDEX revision_page ON revision(pageId, at);

                -- Derived from bodies; rebuilt per page on every body change.
                CREATE TABLE link (
                    sourceId TEXT NOT NULL,
                    target TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    line INTEGER NOT NULL,
                    context TEXT NOT NULL
                );
                CREATE INDEX link_target ON link(kind, target);
                CREATE INDEX link_source ON link(sourceId);

                CREATE TABLE task (
                    pageId TEXT NOT NULL,
                    line INTEGER NOT NULL,
                    text TEXT NOT NULL,
                    due TEXT,
                    checked INTEGER NOT NULL,
                    PRIMARY KEY (pageId, line)
                );
                CREATE INDEX task_due ON task(due);

                CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);

                -- Trigram FTS5: Korean substring search with no morphological analyzer.
                -- External content keyed on page's rowid. Never VACUUM without a
                -- `INSERT INTO page_fts(page_fts) VALUES('rebuild')` afterwards.
                CREATE VIRTUAL TABLE page_fts USING fts5(
                    title, body, content='page', content_rowid='rowid', tokenize='trigram'
                );
                CREATE TRIGGER page_fts_ai AFTER INSERT ON page BEGIN
                    INSERT INTO page_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
                END;
                CREATE TRIGGER page_fts_ad AFTER DELETE ON page BEGIN
                    INSERT INTO page_fts(page_fts, rowid, title, body) VALUES ('delete', old.rowid, old.title, old.body);
                END;
                CREATE TRIGGER page_fts_au AFTER UPDATE OF title, body ON page BEGIN
                    INSERT INTO page_fts(page_fts, rowid, title, body) VALUES ('delete', old.rowid, old.title, old.body);
                    INSERT INTO page_fts(rowid, title, body) VALUES (new.rowid, new.title, new.body);
                END;
                """)
        }
        m.registerMigration("v2-sync") { db in
            // Pages deleted for good (a `deleted: true` op). A late op for one of
            // these ids is ignored, so a deleted page never comes back half-made.
            try db.execute(sql: """
                CREATE TABLE tombstone (id TEXT PRIMARY KEY NOT NULL, hlc TEXT NOT NULL);
                CREATE INDEX outbox_sent ON outbox(sentAt, seq);
                """)
        }
        m.registerMigration("v3-search") { db in
            // Korean search: each page's plain text without spaces
            // (할수있다 finds 할 수 있다) and as 초성 (ㄷㅋ finds 도쿄 in a body).
            // Rows are written by Store.reindex (the forms need Swift); deletes
            // follow the page. The page's own trigram index stays as it is.
            try db.execute(sql: """
                CREATE TABLE page_search (rowid INTEGER PRIMARY KEY, noSpace TEXT NOT NULL, choseong TEXT NOT NULL);
                CREATE VIRTUAL TABLE page_search_fts USING fts5(
                    noSpace, choseong, content='page_search', content_rowid='rowid', tokenize='trigram'
                );
                CREATE TRIGGER page_search_ai AFTER INSERT ON page_search BEGIN
                    INSERT INTO page_search_fts(rowid, noSpace, choseong) VALUES (new.rowid, new.noSpace, new.choseong);
                END;
                CREATE TRIGGER page_search_ad AFTER DELETE ON page_search BEGIN
                    INSERT INTO page_search_fts(page_search_fts, rowid, noSpace, choseong) VALUES ('delete', old.rowid, old.noSpace, old.choseong);
                END;
                CREATE TRIGGER page_search_page_ad AFTER DELETE ON page BEGIN
                    DELETE FROM page_search WHERE rowid = old.rowid;
                END;
                """)
            for row in try Row.fetchAll(db, sql: "SELECT rowid, body FROM page") {
                let forms = PageText.searchForms(row["body"])
                try db.execute(sql: "INSERT INTO page_search(rowid, noSpace, choseong) VALUES (?, ?, ?)",
                               arguments: [row["rowid"] as Int64, forms.noSpace, forms.choseong])
            }
        }
        m.registerMigration("v4-print-template") { db in
            try db.execute(sql: "ALTER TABLE page ADD COLUMN printTemplate TEXT")
        }
        m.registerMigration("v5-blobs-revisions") { db in
            // Attachments: files named by SHA-256 next to the database;
            // `uploaded` = the server has it. Bodies only say `blob:<sha>`.
            // Revisions that sync (conflict losers) carry a uid, so a device
            // applies each one once.
            try db.execute(sql: """
                CREATE TABLE blob (sha TEXT PRIMARY KEY NOT NULL, mime TEXT NOT NULL, size INTEGER NOT NULL,
                                   name TEXT, uploaded INTEGER NOT NULL DEFAULT 0, createdAt DATETIME NOT NULL);
                ALTER TABLE revision ADD COLUMN uid TEXT;
                CREATE UNIQUE INDEX revision_uid ON revision(uid) WHERE uid IS NOT NULL;
                """)
        }
        m.registerMigration("v6-collections-shares") { db in
            // Properties (JSON object, one clock per key in `clocks` as
            // `props.<key>`), a collection's schema and views (JSON arrays),
            // and the share link (`snapshot:<slug>` / `live:<slug>`).
            try db.execute(sql: """
                ALTER TABLE page ADD COLUMN props TEXT NOT NULL DEFAULT '{}';
                ALTER TABLE page ADD COLUMN schema TEXT;
                ALTER TABLE page ADD COLUMN views TEXT;
                ALTER TABLE page ADD COLUMN share TEXT;
                """)
        }
        m.registerMigration("v7-m5") { db in
            // A loose page's property order (JSON array) and a task's
            // repeat rule; tasks are reindexed so existing lines get it.
            try db.execute(sql: """
                ALTER TABLE page ADD COLUMN propOrder TEXT;
                ALTER TABLE task ADD COLUMN repeats TEXT;
                CREATE INDEX IF NOT EXISTS page_kind ON page(kind, dailyDate);
                """)
            let rows = try Row.fetchAll(db, sql: "SELECT id, body FROM page WHERE body LIKE '%- [%' OR body LIKE '%* [%' OR body LIKE '%+ [%'")
            for row in rows {
                let id: String = row["id"]
                try db.execute(sql: "DELETE FROM task WHERE pageId = ?", arguments: [id])
                for t in PageText.index(row["body"]).tasks {
                    try db.execute(sql: "INSERT INTO task(pageId, line, text, due, checked, repeats) VALUES (?, ?, ?, ?, ?, ?)",
                                   arguments: [id, t.line, t.text, t.due, t.checked, t.repeats])
                }
            }
        }
        m.registerMigration("v8-m6") { db in
            // A saved search's query. The link index gains tags
            // (kind `tag`) and links from properties: pages
            // with a `#` after the title marker, or with properties, are
            // indexed again.
            try db.execute(sql: "ALTER TABLE page ADD COLUMN query TEXT")
            for page in try Page.fetchAll(db, sql: "SELECT * FROM page WHERE instr(substr(body, 3), '#') > 0 OR props != '{}'") {
                try Store.reindexLinks(page, db: db)
            }
        }
        m.registerMigration("v9-peers") { db in
            // Nearby: every change to a page, tombstone or synced
            // revision gets a local change number, so a nearby device is sent
            // exactly what changed since the number it acknowledged (its
            // watermark), whatever the change's clock (values from the server
            // can carry old clocks). Kept by triggers, so no write path can
            // forget it. `peer_body`: page bodies a peer gave us (page, clock),
            // so the server's later copy of the same op changes nothing.
            // `body_history`: merge bases (see Store.mergeBase).
            try db.execute(sql: """
                ALTER TABLE page ADD COLUMN syncedClock TEXT;
                CREATE TABLE peer_change (entity TEXT NOT NULL, id TEXT NOT NULL, seq INTEGER NOT NULL, PRIMARY KEY (entity, id));
                CREATE INDEX peer_change_seq ON peer_change(seq);
                CREATE TABLE peer_body (pageId TEXT NOT NULL, hlc TEXT NOT NULL, at DATETIME NOT NULL, PRIMARY KEY (pageId, hlc));
                -- The last few bodies another device is known to have had (from the server, an ack, a
                -- peer), so a merge can start from the one the incoming body was most likely made from.
                CREATE TABLE body_history (pageId TEXT NOT NULL, hlc TEXT NOT NULL, body TEXT NOT NULL, PRIMARY KEY (pageId, hlc));
                \(Self.peerTrigger("peer_page_ai", "AFTER INSERT ON page", "'page'", "new.id"))
                \(Self.peerTrigger("peer_page_au", "AFTER UPDATE OF clocks ON page WHEN old.clocks IS NOT new.clocks", "'page'", "new.id"))
                \(Self.peerTrigger("peer_tomb_ai", "AFTER INSERT ON tombstone", "'page'", "new.id"))
                \(Self.peerTrigger("peer_tomb_au", "AFTER UPDATE ON tombstone", "'page'", "new.id"))
                \(Self.peerTrigger("peer_rev_ai", "AFTER INSERT ON revision WHEN new.uid IS NOT NULL", "'revision'", "new.uid"))
                INSERT INTO peer_change(entity, id, seq) SELECT 'page', id, row_number() OVER (ORDER BY updatedAt) FROM page;
                INSERT OR REPLACE INTO peer_change(entity, id, seq)
                    SELECT 'page', id, (SELECT coalesce(max(seq), 0) FROM peer_change) + row_number() OVER (ORDER BY id) FROM tombstone;
                INSERT INTO peer_change(entity, id, seq)
                    SELECT 'revision', uid, (SELECT coalesce(max(seq), 0) FROM peer_change) + row_number() OVER (ORDER BY id)
                    FROM revision WHERE uid IS NOT NULL;
                """)
        }
        m.registerMigration("v10-lineage") { db in
            // A body's lineage (`BodyLineage`), on the page and on each
            // remembered body, so a merge starts from a body both sides had.
            // `tombstone.hidden`: fields newer than the delete (JSON
            // `{key: [value, clock]}`), kept out of sight; a newer create
            // brings the page back with them, as on the server.
            try db.execute(sql: """
                ALTER TABLE page ADD COLUMN bodyVV TEXT;
                ALTER TABLE body_history ADD COLUMN vv TEXT;
                ALTER TABLE tombstone ADD COLUMN hidden TEXT;
                -- What made an entity's last change, when it was one remote op and nothing of ours:
                -- the server seq it came with, the device that wrote it, and the entity's change
                -- number before it. A peer that has applied that seq, or that wrote the change to a
                -- state it already had, isn't offered it again.
                ALTER TABLE peer_change ADD COLUMN serverSeq INTEGER;
                ALTER TABLE peer_change ADD COLUMN origin TEXT;
                ALTER TABLE peer_change ADD COLUMN prevSeq INTEGER;
                -- A page made again under its tombstone (its create not acked yet): the
                -- delete is now its floor, and the tombstone goes.
                UPDATE page SET clocks = json_set(clocks, '$.deleted', (SELECT hlc FROM tombstone t WHERE t.id = page.id))
                    WHERE id IN (SELECT id FROM tombstone);
                DELETE FROM tombstone WHERE id IN (SELECT id FROM page);
                """)
        }
        m.registerMigration("v11-parked") { db in
            // An op or snapshot entity from the server or a nearby device that couldn't be read
            // or applied: kept as it came (`raw`, JSON) and tried again later, so one bad entity
            // never stops the rest of a sync (a first sync used to retry forever).
            try db.execute(sql: """
                CREATE TABLE parked_op (opId TEXT PRIMARY KEY NOT NULL, source TEXT NOT NULL, raw TEXT NOT NULL,
                                        error TEXT NOT NULL, at DATETIME NOT NULL);
                """)
        }
        m.registerMigration("v12-blob-refused") { db in
            // A blob the server refused for good (too large, a hash mismatch): kept here, never
            // retried, so it can't hold back every attachment added after it.
            try db.execute(sql: "ALTER TABLE blob ADD COLUMN refused INTEGER NOT NULL DEFAULT 0")
        }
        return m
    }

    /// A trigger that gives `id` of `entity` the next local change number (v9-peers).
    private static func peerTrigger(_ name: String, _ on: String, _ entity: String, _ id: String) -> String {
        """
        CREATE TRIGGER \(name) \(on) BEGIN
            INSERT OR REPLACE INTO peer_change(entity, id, seq)
            VALUES (\(entity), \(id), (SELECT coalesce(max(seq), 0) + 1 FROM peer_change));
        END;
        """
    }
}

struct OutboxRow: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "outbox"
    var seq: Int64?
    var opId: String
    var entity: String
    var entityId: String
    var fields: [String: JSONValue]
    var hlc: String
    var device: String
    var createdAt: Date
    var sentAt: Date?

    var op: SyncOp {
        SyncOp(opId: opId, entity: entity, id: entityId, fields: fields, hlc: HLC(hlc) ?? HLC(wallMs: 0, counter: 0, node: device), device: device)
    }
}

struct RevisionRow: Codable, Sendable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "revision"
    var id: Int64?
    var pageId: String
    var body: String
    var at: Date
    var device: String
    var reason: String
    /// Set for revisions that sync: the entity id of their `revision` op.
    var uid: String? = nil
}

/// A saved earlier version of a page (a safety net).
public struct Revision: Sendable, Hashable, Identifiable {
    public var id: Int64
    public var body: String
    public var at: Date
    public var reason: Reason
    /// The device that kept it; an agent's (`agent-<name>`) names the agent.
    public var device: String = ""

    /// The agent that made the change this version was kept before, if one did.
    public var agentName: String? { Agent.name(fromDevice: device) }

    /// Why a version was kept, as stored and synced (another device may send one this one doesn't know).
    public struct Reason: RawRepresentable, Sendable, Hashable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        /// Before an edit, at most every 30 minutes.
        public static let edit = Reason(rawValue: "edit")
        /// Lost a merge with another window on this device.
        public static let conflict = Reason(rawValue: "conflict")
        /// Lost a merge with another device.
        public static let sync = Reason(rawValue: "sync")
        /// Before reverting to an earlier version.
        public static let restore = Reason(rawValue: "restore")
        /// Before an agent changed the body.
        public static let agent = Reason(rawValue: "agent")
        /// A day's body from the Trash, before the day started over from the template.
        public static let trash = Reason(rawValue: "trash")

        /// A conflict's loser also goes to the other devices, and the body
        /// before an agent's edit, so every device can undo it, and a trashed
        /// day's body that a new start replaced.
        var syncs: Bool { self == .conflict || self == .sync || self == .agent || self == .trash }
    }
}

extension JSONValue {
    /// Any Codable value as JSON (schema and views travel as JSON arrays).
    init<T: Encodable>(encoding value: T) {
        let data = (try? JSONEncoder().encode(value)) ?? Data("null".utf8)
        self = (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
    }

    func decode<T: Decodable>(_ type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
