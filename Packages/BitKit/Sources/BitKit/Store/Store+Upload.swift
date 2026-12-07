import Foundation
import CryptoKit
import GRDB

/// Joining a server's vault with notes already here: a local-only store, or
/// one signed out of another vault. The outbox holds only this device's own
/// unsent edits; what came from nearby devices or an earlier server isn't in
/// it. So before the first connect, every page, tombstone and synced
/// revision goes into the outbox as it stands, each field with its own clock
/// (the same ops a nearby device gets). The server's newest-wins rule and the
/// other devices' merges then treat it like any late device: nothing newer is
/// overwritten, and the vault ends up with the whole store.
///
/// Each op's id comes from this device, the entity and the clock, so joining a
/// vault that already has these notes (signing in again, a device re-added
/// after Remove) is a no-op there: the server keeps one op per id.
/// Attachments and share pages count as not uploaded: the new vault has none of them.
extension Store {
    /// Ready for a new vault: `lastSeq` 0 (the next connect bootstraps from
    /// its snapshot), every entity queued to upload, every attachment and share page
    /// marked as not on the server. `meta` is written in the same transaction (the
    /// server's address): a failure leaves the store as it was. Returns how many ops.
    @discardableResult
    public func prepareForNewVault(setting meta: [String: String] = [:]) async throws -> Int {
        let n = try await pool.write { [deviceId] db -> Int in
            try Self.setMeta(Self.lastSeqKey, "0", db: db)
            try db.execute(sql: "UPDATE blob SET uploaded = 0, refused = 0")
            try db.execute(sql: "DELETE FROM meta WHERE key LIKE ? ESCAPE '\\'",
                           arguments: [ShareSync.metaPrefix.replacingOccurrences(of: "_", with: "\\_") + "%"])
            let rows = try Row.fetchAll(db, sql: "SELECT entity, id FROM peer_change ORDER BY seq")
            let now = Date()
            var n = 0
            for row in rows {
                let entity: String = row["entity"], id: String = row["id"]
                for op in try Self.peerOps(entity: entity, id: id, known: [:], device: deviceId, peer: "", db: db) {
                    try OutboxRow(seq: nil, opId: Self.uploadOpId(device: deviceId, op: op), entity: op.entity, entityId: op.id,
                                  fields: op.fields, hlc: op.hlc.description, device: deviceId, createdAt: now, sentAt: nil)
                        .insert(db, onConflict: .ignore)
                    n += db.changesCount
                }
            }
            for (key, value) in meta { try Self.setMeta(key, value, db: db) }
            return n
        }
        if n > 0 { localChangesContinuation.yield() }
        return n
    }

    /// The same op from the same store always gets the same id (the server's limit is 80 characters
    /// of `[A-Za-z0-9_:.-]`, so it's hashed).
    static func uploadOpId(device: String, op: SyncOp) -> String {
        let digest = SHA256.hash(data: Data("\(device)|\(op.entity)|\(op.id)|\(op.hlc.description)".utf8))
        return "up-" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Signed out (or the token revoked): the next vault starts from its snapshot. Notes and
    /// unsent edits stay.
    public func forgetVault() async throws {
        try await pool.write { db in try Self.setMeta(Self.lastSeqKey, "0", db: db) }
    }
}
