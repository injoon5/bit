import Foundation
import GRDB

extension Store {
    // MARK: - Daily notes

    /// Today's (or any day's) note, created from the template if it doesn't exist.
    /// Its id is derived from the date, so creating it on two devices is a no-op merge.
    @discardableResult
    public func dailyPage(_ iso: String) async throws -> Page {
        let id = PageID.daily(iso)
        // Made (or found): no longer an unsaved day, here or in an editor showing it.
        if let p = page(id), p.trashedAt == nil {
            unsavedDays.withLock { $0[id] = nil }
            return p
        }
        let page = try await write { tx in try Self.makeDaily(iso, tx: tx) }
        unsavedDays.withLock { $0[id] = nil }
        return page
    }

    /// The day's page, brought back from the Trash or made from the template.
    static func makeDaily(_ iso: String, tx: Tx) throws -> Page {
        let id = PageID.daily(iso)
        if let existing = try Page.fetchOne(tx.db, key: id) {
            guard existing.trashedAt != nil else { return existing }
            var page = existing
            page.trashedAt = nil
            try commit(&page, old: existing, tx: tx)
            return page
        }
        // Opened again after being deleted for good: a newer full create brings the id back.
        var page = Page(id: id, sortKey: iso, kind: .daily, body: try dailyBody(iso, db: tx.db),
                        createdAt: tx.now, dailyDate: iso)
        try reviving(&page, db: tx.db)
        try commit(&page, old: nil, tx: tx)
        return page
    }

    /// A day to show without making its page (stepping through days, a date link): its page,
    /// or with none yet (or only one in the Trash) the page it would be, unsaved, with its id
    /// and the template's text. The first write to that id makes it, with that write
    /// (`modify`): visiting days writes nothing, and nothing typed is lost. A day in the Trash
    /// starts over from the template; its old body is kept as a revision when it does
    /// (`makeUnsaved`).
    public nonisolated func dailyDraft(_ iso: String) -> Page {
        let id = PageID.daily(iso)
        if let p = page(id), p.trashedAt == nil {
            unsavedDays.withLock { $0[id] = nil }
            return p
        }
        unsavedDays.withLock { $0[id] = iso }
        return Self.draft(iso, body: (try? pool.read { db in try Self.dailyBody(iso, db: db) }) ?? DailyNotes.body(for: iso, template: nil))
    }

    /// The unsaved day `id` names: opened with `dailyDraft`, not made yet (nil once it is,
    /// here or by a page that came from elsewhere).
    public nonisolated func unsavedDay(_ id: String) -> Page? {
        guard let iso = unsavedDays.withLock({ $0[id] }) else { return nil }
        let draft = try? pool.read { db -> Page? in
            if let p = try Page.fetchOne(db, key: id), p.trashedAt == nil { return nil }
            return Self.draft(iso, body: try Self.dailyBody(iso, db: db))
        }
        if draft == nil { unsavedDays.withLock { $0[id] = nil } }
        return draft
    }

    /// The page `id` names, or the unsaved day it names (what an editor shows).
    public nonisolated func pageOrUnsavedDay(_ id: String) -> Page? {
        unsavedDay(id) ?? page(id)
    }

    /// Makes the unsaved day `id` names as it shows (a page action that needs the page: share,
    /// export): the template's text, even over a page in the Trash (whose body is kept).
    public func makeUnsavedDay(_ id: String) async throws {
        guard unsavedDays.withLock({ $0[id] }) != nil else { return }
        try await modify(id) { _, _ in }
    }

    /// The first write to an unsaved day (`modify`): the page it showed, made. With none, it is
    /// made from the template. One in the Trash comes back as the day started over, the
    /// template's text the editor showed; its old body is kept as a revision first, whenever
    /// the last one was, so starting a trashed day over never loses it. One that arrived
    /// meanwhile (sync) is used as it is.
    static func makeUnsaved(_ iso: String, tx: Tx) throws -> Page {
        let id = PageID.daily(iso)
        guard let existing = try Page.fetchOne(tx.db, key: id) else { return try makeDaily(iso, tx: tx) }
        guard existing.trashedAt != nil else { return existing }
        if !existing.body.isEmpty {
            try keepRevision(pageId: id, body: existing.body, reason: .trash, device: tx.device, tx: tx)
        }
        var page = existing
        page.trashedAt = nil
        _ = page.setBody(try dailyBody(iso, db: tx.db), now: tx.now)
        try commit(&page, old: existing, tx: tx)
        return page
    }

    /// Drops the unsaved days among `ids` whose page now exists (it came from elsewhere): a
    /// later write goes to that page, and it stays in the Trash if it goes there.
    nonisolated func forgetMadeDays(_ ids: some Sequence<String>, db: Database) throws {
        let unsaved = unsavedDays.withLock { days in ids.filter { days[$0] != nil } }
        for id in unsaved {
            guard let p = try Page.fetchOne(db, key: id), p.trashedAt == nil else { continue }
            unsavedDays.withLock { $0[id] = nil }
        }
    }

    private static func draft(_ iso: String, body: String) -> Page {
        Page(id: PageID.daily(iso), sortKey: iso, kind: .daily, body: body, createdAt: Date(), dailyDate: iso)
    }

    /// The daily template page, created on first use.
    public func dailyTemplate() async throws -> Page {
        if let p = page(PageID.dailyTemplate) { return p }
        return try await write { tx in
            if let p = try Page.fetchOne(tx.db, key: PageID.dailyTemplate) { return p }
            var page = Page(id: PageID.dailyTemplate, sortKey: "0", kind: .template, body: DailyNotes.defaultTemplate, createdAt: tx.now)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// The daily template's body, when this device has the template page.
    static func templateBody(_ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT body FROM page WHERE id = ?", arguments: [PageID.dailyTemplate])
    }

    /// A new daily note's body. Two devices that make the same day on their
    /// own write the same text, the base of their merge (`implicitBase`).
    static func dailyBody(_ iso: String, db: Database) throws -> String {
        PageText.normalizedBody(DailyNotes.body(for: iso, template: try templateBody(db) ?? DailyNotes.defaultTemplate))
    }

    /// Daily notes titled by their date ("2026-11-29"), once per store: a note still carrying
    /// the day in words it was made with ("Saturday, November 29", `DailyNotes.wordTitles`)
    /// gets its date as its title; a title written by hand stays. Each rename is an edit like
    /// any other (it syncs; another device renaming the same note writes the same line).
    @discardableResult
    public func retitleDailyNotes() async throws -> Int {
        let done = "dailyTitlesAreDates"
        guard meta(done) == nil else { return 0 }
        let days = try await pool.read { db in
            try Row.fetchAll(db, sql: "SELECT id, dailyDate FROM page WHERE kind = 'daily' AND dailyDate IS NOT NULL")
                .map { (id: $0["id"] as String, iso: $0["dailyDate"] as String) }
        }
        var renamed = 0
        for day in days {
            guard let body = page(day.id)?.body, let line = body.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first,
                  line.hasPrefix("# "), DailyNotes.wordTitles(for: day.iso).contains(String(line.dropFirst(2))) else { continue }
            let iso = day.iso
            try await modify(day.id) { page, tx in
                let parts = page.body.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                guard let first = parts.first, first.hasPrefix("# "), DailyNotes.wordTitles(for: iso).contains(String(first.dropFirst(2))) else { return }
                page.setBody("# \(iso)" + (parts.count > 1 ? "\n" + parts[1] : ""), now: tx.now)
            }
            renamed += 1
        }
        setMeta(done, "1")
        return renamed
    }
}
