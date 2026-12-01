import Foundation
import GRDB

/// Remote ops that couldn't be read or applied (soak): one bad entity never stops a sync.
///
/// Before, one op that threw (a constraint, a value this version can't take) failed the whole
/// `applyRemote` transaction, so a first sync retried the same snapshot forever and a live op
/// or a nearby device's batch blocked everything after it. Now each op applies in a savepoint;
/// one that fails is rolled back alone and parked in `parked_op` as it came (its JSON), with
/// its source and the error, and the rest goes on (`lastSeq` and peer watermarks move past it).
/// Parked ops are tried again after every batch that applied something; one that applies then
/// leaves the table. Nothing is shown: sync stays invisible.
///
/// The one known case is resolved instead of parked: a second page claiming a day another page
/// already has (`claimDay`).
extension Store {

    static let unreadable = "unreadable"
    static let unknownEntity = "unknown entity or clock"

    enum ParkReason: Error, CustomStringConvertible {
        case unreadable
        var description: String { "unreadable" }
    }

    /// Ops parked so far (tests, diagnostics).
    nonisolated var parkedCount: Int {
        (try? pool.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM parked_op") }) ?? 0
    }

    /// An error that belongs to the op (park it), not to the device (a full disk, I/O: the
    /// whole batch fails and is tried again, as before).
    static func parks(_ error: any Error) -> Bool {
        guard let e = error as? DatabaseError else { return true }
        return [.SQLITE_CONSTRAINT, .SQLITE_MISMATCH, .SQLITE_TOOBIG, .SQLITE_RANGE].contains(e.resultCode)
    }

    static func park(_ op: SyncOp, source: RemoteSource, error: String, db: Database) throws {
        let value: JSONValue = op.entity == SyncOp.unreadableEntity ? op.fields["raw"] ?? .null : JSONValue(encoding: op)
        let raw = String(decoding: try JSONEncoder.sorted.encode(value), as: UTF8.self)
        let from: String
        switch source { case .server: from = "server"; case .peer(let p): from = "peer:" + p }
        try db.execute(sql: "INSERT OR REPLACE INTO parked_op(opId, source, raw, error, at) VALUES (?, ?, ?, ?, ?)",
                       arguments: [op.opId, from, raw, error, Date()])
    }

    /// Parked ops this version can apply, tried again in order (the oldest 100 per batch). Ops it
    /// can't read stay parked for a later version or a repair.
    nonisolated func retryParked(db: Database, result: inout RemoteResult) throws {
        // (What this version can't read waits for a later one, and never crowds out what it can apply.)
        let rows = try Row.fetchAll(db, sql: """
            SELECT opId, source, raw FROM parked_op WHERE error NOT IN (?, ?) ORDER BY at, opId LIMIT 100
            """, arguments: [Self.unreadable, Self.unknownEntity])
        for row in rows {
            let raw: String = row["raw"], from: String = row["source"]
            guard let op = try? JSONDecoder().decode(SyncOp.self, from: Data(raw.utf8)),
                  op.entity == "page" || op.entity == "revision", let hlc = HLC(op.hlc) else { continue }
            let source: RemoteSource = from.hasPrefix("peer:") ? .peer(String(from.dropFirst(5))) : .server
            if try applyIsolated(op, hlc: hlc, source: source, db: db, result: &result, track: false) {
                try db.execute(sql: "DELETE FROM parked_op WHERE opId = ?", arguments: [row["opId"] as String])
            }
        }
    }

    // MARK: - Two pages for one day

    /// A day belongs to one page: its id is the day's (`PageID.daily`), so two devices that make
    /// the same day make the same page. A second page claiming a day (an older client, a script
    /// writing ops straight to the server) can't be stored next to the first (`dailyDate` is
    /// unique), and used to stop every sync that met it. The day's own page keeps it (else the
    /// smaller id, so every device picks the same one); the other becomes an ordinary note at
    /// the end of the top level, text and properties kept, as a local edit that reaches the
    /// server and every device (as `rehomeOrphans` does).
    ///
    /// Called before `page` is written. Returns true when `page` itself gives the day up: the
    /// caller writes it without the day, then calls `giveUpDay`.
    nonisolated func claimDay(_ page: inout Page, old: Page?, db: Database, result: inout RemoteResult) throws -> Bool {
        guard let day = page.dailyDate, day != old?.dailyDate,
              let other = try Page.fetchOne(db, sql: "SELECT * FROM page WHERE dailyDate = ? AND id != ?", arguments: [day, page.id])
        else { return false }
        let own = PageID.daily(day)
        if other.id == own || (page.id != own && other.id < page.id) {
            page.dailyDate = nil
            return true
        }
        var note = other
        try Self.makeNote(&note, db: db)
        try Self.commit(&note, old: other, tx: try tx(db))
        result.rehomed.append(other.id)
        return false
    }

    /// `page` (written without its day, `claimed` the day it came with) gives the day up for good.
    nonisolated func giveUpDay(_ page: Page, claimed day: String, db: Database, result: inout RemoteResult) throws {
        var old = page
        old.dailyDate = day
        var note = page
        try Self.makeNote(&note, db: db)
        try Self.commit(&note, old: old, tx: try tx(db))
        result.rehomed.append(page.id)
    }

    private static func makeNote(_ page: inout Page, db: Database) throws {
        page.kind = .note
        page.dailyDate = nil
        page.parentId = nil
        page.sortKey = try endOfTopLevel(excluding: page.id, db: db)
    }
}
