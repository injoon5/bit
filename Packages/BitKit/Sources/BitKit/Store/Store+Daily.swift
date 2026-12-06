import Foundation
import GRDB

extension Store {
    // MARK: - Daily notes

    /// Today's (or any day's) note, created from the template if it doesn't exist.
    /// Its id is derived from the date, so creating it on two devices is a no-op merge.
    @discardableResult
    public func dailyPage(_ iso: String, locale: Locale = DailyNotes.titleLocale) async throws -> Page {
        let id = PageID.daily(iso)
        if let p = page(id), p.trashedAt == nil { return p }
        return try await write { tx in
            if let existing = try Page.fetchOne(tx.db, key: id) {
                guard existing.trashedAt != nil else { return existing }
                var page = existing
                page.trashedAt = nil
                try Self.commit(&page, old: existing, tx: tx)
                return page
            }
            // Opened again after being deleted for good: a newer full create brings the id back.
            var page = Page(id: id, sortKey: iso, kind: .daily, body: try Self.dailyBody(iso, locale: locale, db: tx.db),
                            createdAt: tx.now, dailyDate: iso)
            try Self.reviving(&page, db: tx.db)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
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
    static func dailyBody(_ iso: String, locale: Locale = DailyNotes.titleLocale, db: Database) throws -> String {
        PageText.normalizedBody(DailyNotes.body(for: iso, template: try templateBody(db) ?? DailyNotes.defaultTemplate, locale: locale))
    }
}
