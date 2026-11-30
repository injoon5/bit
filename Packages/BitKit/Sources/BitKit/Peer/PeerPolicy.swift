import Foundation

/// When Nearby runs (M9, the owner's rules), the same on both apps:
///
/// - only when signed in, the server lists the `peers` feature and gave us
///   the vault's peer key: a device that isn't signed in has nothing to
///   offer and nothing to be trusted with;
/// - only when the vault has at least one other device (`GET /api/devices`,
///   cached): a single-device vault never asks for local network access, so
///   no surprise permission prompt;
/// - only while the app is active (Mac: awake; iPhone: in the foreground).
///
/// Local network access denied: `PeerSync` stops quietly; the server syncs.
public enum PeerPolicy {
    public static func shouldRun(signedIn: Bool, serverHasPeers: Bool, hasKey: Bool, otherDevices: Int, active: Bool) -> Bool {
        signedIn && serverHasPeers && hasKey && otherDevices > 0 && active
    }

    /// The service type a store uses: a scratch store never even sees a real device.
    public static func serviceType(scratch: Bool) -> String {
        scratch ? PeerSync.testServiceType : PeerSync.serviceType
    }
}

extension HTTPSyncTransport {
    /// The vault's peer key and id (`GET /api/peer-key`, feature `peers`).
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
