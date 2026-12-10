import Foundation
import GRDB

extension Store {
    // MARK: - Daily notes

    /// Today's (or any day's) note, created from the template if it doesn't exist.
    /// Its id is derived from the date, so creating it on two devices is a no-op merge.
    @discardableResult
    public func dailyPage(_ iso: String) async throws -> Page {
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
            var page = Page(id: id, sortKey: iso, kind: .daily, body: try Self.dailyBody(iso, db: tx.db),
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
