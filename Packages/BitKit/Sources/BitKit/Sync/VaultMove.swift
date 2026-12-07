import Foundation

/// Moving a device between vaults in the order that strands nothing. The app owns the
/// Keychain and the engine; this owns the order.
///
/// Joining (a setup, recovery or pairing code, or a web sign-in's token):
/// 1. `redeem`: until it answers, nothing here changes, so a used code or no network
///    leaves the device signed in where it was.
/// 2. `keep` stores the new token before anything else can fail: the server has
///    already spent the code (and rotated the recovery code).
/// 3. The store is queued for the new vault and its address switched, in one
///    transaction: a failure leaves the old address and nothing queued, and throws
///    `JoinFailed` with the recovery code, which must still be shown.
/// 4. `leaveOld` (revoke the previous server's token) only once the new one is in place.
///
/// Leaving: sync stops first; the token and the vault position are forgotten only if the
/// same sign-in is still current then (a join can finish while sync stops).
@MainActor
public enum VaultMove {
    /// The join failed after the server issued a token: `recovery` is the vault's new recovery
    /// code, the only copy there is.
    public struct JoinFailed: Error, LocalizedError {
        public var recovery: String?
        public var underlying: any Error
        public var errorDescription: String? {
            "Couldn’t get this device ready for the new server: \(underlying.localizedDescription)"
        }
    }

    @discardableResult
    public static func join(store: Store, server: URL, addressKey: String,
                            redeem: () async throws -> HTTPSyncTransport.Redeemed,
                            keep: (HTTPSyncTransport.Redeemed) -> Void,
                            leaveOld: () async -> Void) async throws -> HTTPSyncTransport.Redeemed {
        let redeemed = try await redeem()
        keep(redeemed)
        do {
            try await store.prepareForNewVault(setting: [addressKey: server.absoluteString])
        } catch {
            throw JoinFailed(recovery: redeemed.recovery, underlying: error)
        }
        await leaveOld()
        return redeemed
    }

    /// Signs out the sign-in `isCurrent` checks for. Returns whether it did (false: another
    /// sign-in replaced it while sync stopped, and is left alone).
    @discardableResult
    public static func leave(store: Store, isCurrent: () -> Bool, stop: () async -> Void, forget: () -> Void) async -> Bool {
        await stop()
        guard isCurrent() else { return false }
        forget()
        try? await store.forgetVault()
        return true
    }
}
