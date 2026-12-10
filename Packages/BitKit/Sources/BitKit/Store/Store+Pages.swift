import Foundation
import GRDB

extension Store {
    // MARK: - Creating

    /// Creates a page at the end of `parentId`'s children (or right after `afterId`).
    @discardableResult
    public func createPage(title: String = "", body: String? = nil, parentId: String? = nil,
                           after afterId: String? = nil, kind: PageKind = .note) async throws -> Page {
        try await write { tx in
            let siblings = try Self.siblingKeys(parentId: parentId, excluding: nil, db: tx.db)
            let key: String
            if let afterId, let i = siblings.firstIndex(where: { $0.id == afterId }) {
                key = FractionalIndex.between(siblings[i].key, i + 1 < siblings.count ? siblings[i + 1].key : nil)
            } else {
                key = FractionalIndex.between(siblings.last?.key, nil)
            }
            let text = PageText.normalizedBody(body ?? (title.isEmpty ? "" : "# \(title)\n"))
            var page = Page(id: PageID.make(now: tx.now), parentId: parentId, sortKey: key, kind: kind, body: text, createdAt: tx.now)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// File ▸ Duplicate: a copy of a page (or a collection's definition) right
    /// after it, titled "<title> copy", with its properties, icon and Aa
    /// settings. Not its subpages or rows, not its pin, share link or history.
    /// Daily notes and the template can't be duplicated (nil).
    @discardableResult
    public func duplicate(_ id: String) async throws -> Page? {
        try await write { tx in
            let original = try Self.fetch(id, tx.db)
            guard original.kind == .note || original.kind == .collection else { return nil }
            let siblings = try Self.siblingKeys(parentId: original.parentId, excluding: nil, db: tx.db)
            let i = siblings.firstIndex { $0.id == id }
            let key = FractionalIndex.between(i.map { siblings[$0].key } ?? siblings.last?.key,
                                              i.flatMap { $0 + 1 < siblings.count ? siblings[$0 + 1].key : nil })
            let title = original.title.isEmpty ? "" : original.title + " copy"
            let body = PageText.normalizedBody(PageText.body(original.body, withTitle: title))
            var page = Page(id: PageID.make(now: tx.now), parentId: original.parentId, sortKey: key, kind: original.kind,
                            body: body, createdAt: tx.now)
            page.icon = original.icon
            page.iconColor = original.iconColor
            page.font = original.font
            page.width = original.width
            page.printTemplate = original.printTemplate
            page.props = original.props
            page.propOrder = original.propOrder
            page.schema = original.schema
            page.views = original.views
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    // MARK: - Editing

    /// Saves an edited body (debounced by the editor). Derives the title,
    /// restores the title's `#`, reindexes, and keeps a revision at most every
    /// 30 minutes of editing (a safety net).
    @discardableResult
    public func updateBody(_ id: String, body: String) async throws -> Page {
        try await modify(id) { page, tx in
            let previous = page.body
            guard page.setBody(body, now: tx.now), !tx.isAgent else { return }
            let lastRevision = try Date.fetchOne(tx.db, sql: "SELECT max(at) FROM revision WHERE pageId = ?", arguments: [page.id])
            if !previous.isEmpty, lastRevision.map({ tx.now.timeIntervalSince($0) > 30 * 60 }) ?? true {
                var r = RevisionRow(id: nil, pageId: page.id, body: previous, at: tx.now, device: tx.device, reason: Revision.Reason.edit.rawValue)
                try r.insert(tx.db)
            }
        }
    }

    /// Keeps a version that lost a merge or is about to be replaced.
    /// A conflict's loser also goes to the other devices.
    public func addRevision(_ id: String, body: String, reason: Revision.Reason) async throws {
        try await write { tx in try Self.keepRevision(pageId: id, body: body, reason: reason, device: tx.device, tx: tx) }
    }

    /// How long an agent's burst of body changes keeps one revision (asks-3).
    static let agentBurst: TimeInterval = 10 * 60

    /// An agent's body change that continues its burst (asks-3, the Worker's `Writer.setBody`
    /// does the same): the page's newest revision is this agent's, under `agentBurst` old, and
    /// nobody else changed the body since the agent last did (its body clock is still the
    /// agent's last write here). That revision already holds the body from before the burst.
    static func continuesAgentBurst(_ old: Page, tx: Tx) throws -> Bool {
        guard let clock = old.clocks["body"], tx.agentBodies.lastWrite(old.id, device: tx.device) == clock,
              let newest = try RevisionRow.fetchOne(tx.db, sql: "SELECT * FROM revision WHERE pageId = ? ORDER BY at DESC, id DESC LIMIT 1",
                                                    arguments: [old.id]) else { return false }
        return newest.reason == Revision.Reason.agent.rawValue && newest.device == tx.device
            && tx.now.timeIntervalSince(newest.at) < agentBurst
    }

    static func keepRevision(pageId: String, body: String, reason: Revision.Reason, device: String, tx: Tx) throws {
        var r = RevisionRow(id: nil, pageId: pageId, body: body, at: tx.now, device: device, reason: reason.rawValue)
        if reason.syncs {
            // A merge's loser is named by its text: two devices that both merge the same
            // two versions (a nearby device and the server) keep one revision, not two. So is
            // the body before an agent's edit: agents on two devices editing the same
            // version kept it twice, two identical entries in Revert To.
            let named = reason == .sync || reason == .agent || reason == .trash
            let uid = reason == .sync ? PageID.syncRevision(pageId: pageId, body: body)
                : reason == .agent ? PageID.agentRevision(pageId: pageId, body: body)
                : reason == .trash ? PageID.trashRevision(pageId: pageId, body: body) : UUID().uuidString.lowercased()
            if named, try Int.fetchOne(tx.db, sql: "SELECT 1 FROM revision WHERE uid = ?", arguments: [uid]) != nil { return }
            r.uid = uid
            try OutboxRow(seq: nil, opId: UUID().uuidString.lowercased(), entity: "revision", entityId: uid,
                          fields: RevisionFields.encode(r),
                          hlc: tx.hlc.description, device: tx.device, createdAt: tx.now, sentAt: nil).insert(tx.db)
        }
        try r.insert(tx.db)
    }

    /// Restores a revision as the current body (the current body becomes a revision first).
    public func restoreRevision(_ pageId: String, revision: Int64) async throws {
        try await modify(pageId) { page, tx in
            guard let rev = try RevisionRow.fetchOne(tx.db, key: revision) else { return }
            var keep = RevisionRow(id: nil, pageId: page.id, body: page.body, at: tx.now, device: tx.device, reason: Revision.Reason.restore.rawValue)
            try keep.insert(tx.db)
            page.setBody(rev.body, now: tx.now)
        }
    }

    /// Renames a page by rewriting its first line (the title *is* the first line).
    public func rename(_ id: String, to title: String) async throws {
        try await modify(id) { page, tx in page.setBody(PageText.body(page.body, withTitle: title), now: tx.now) }
    }

    /// Ticks or unticks the task on `line` (0-based) of a page's body.
    public func toggleTask(_ id: String, line: Int) async throws {
        try await modify(id) { page, tx in
            guard let edit = EditCommands.toggleTask(in: page.body, line: line) else { return }
            page.setBody(edit, now: tx.now)
        }
    }

    public func setPinned(_ id: String, _ pinned: Bool) async throws {
        try await modify(id) { page, _ in page.pinned = pinned }
    }

    /// Icon symbol and color. `nil` resets to the default.
    public func setIcon(_ id: String, symbol: String?, color: String?) async throws {
        try await modify(id) { page, _ in
            page.icon = symbol
            page.iconColor = color
        }
    }

    /// Per-page "Aa" settings, one at a time (nil = the default), so a change
    /// synced in meanwhile to the other one isn't written back over.
    public func setFont(_ id: String, _ font: String?) async throws {
        try await modify(id) { page, _ in page.font = font }
    }

    public func setWidth(_ id: String, _ width: String?) async throws {
        try await modify(id) { page, _ in page.width = width }
    }

    /// The print template; nil = the default for the page's kind.
    public func setPrintTemplate(_ id: String, _ template: String?) async throws {
        try await modify(id) { page, _ in page.printTemplate = template }
    }
}
