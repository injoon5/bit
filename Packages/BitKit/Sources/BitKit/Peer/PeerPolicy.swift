import Foundation

/// When Nearby runs (the owner's rules), the same on both apps:
///
/// - only when signed in and the server gave us the vault's peer key: a device that isn't signed in has nothing to
///   offer and nothing to be trusted with;
/// - only when the vault has at least one other device (`GET /api/devices`,
///   cached): a single-device vault never asks for local network access, so
///   no surprise permission prompt;
/// - only while the app is active (Mac: awake; iPhone: in the foreground).
///
/// Local only (no server): only once paired with another device by QR code
/// (`LocalVault`), and only while active. Pairing is the moment the local
/// network prompt can appear, never before.
///
/// Local network access denied: `PeerSync` stops quietly; the server syncs.
public enum PeerPolicy {
    public static func shouldRun(signedIn: Bool, hasKey: Bool, otherDevices: Int, active: Bool) -> Bool {
        signedIn && hasKey && otherDevices > 0 && active
    }

    public static func shouldRunLocal(paired: Bool, active: Bool) -> Bool {
        paired && active
    }

    /// The service type a store uses: a scratch store never even sees a real device.
    public static func serviceType(scratch: Bool) -> String {
        scratch ? PeerSync.testServiceType : PeerSync.serviceType
    }
}

extension HTTPSyncTransport {
    /// The vault's peer key and id (`GET /api/peer-key`).
    public struct PeerKey: Codable, Sendable, Equatable {
        /// 32 bytes, base64.
        public var key: String
        public var vault: String

        public var keyData: Data? { Data(base64Encoded: key).flatMap { $0.count == 32 ? $0 : nil } }
    }

    public func peerKey() async throws -> PeerKey {
        try await get("api/peer-key", as: PeerKey.self)
    }
}
