import SwiftUI
import BitKit

/// Settings ▸ Sync: sign in or out, and this account's devices (list, revoke).
/// The only sync UI in the app (PLAN §0.3): no status, no "last synced".
/// A SwiftUI form, which the plan allows for Settings.
@MainActor @Observable
final class SyncSettingsModel {
    var signedIn = SyncController.shared.isSignedIn
    var devices: [HTTPSyncTransport.Device] = []
    var current: String?
    var busy = false
    var error: String?

    init() {
        SyncController.shared.onChange = { [weak self] in
            guard let self else { return }
            self.signedIn = SyncController.shared.isSignedIn
            Task { await self.load() }
        }
    }

    var server: String { SyncController.shared.server.host() ?? SyncController.shared.server.absoluteString }

    func load() async {
        guard let transport = SyncController.shared.transport() else {
            devices = []
            return
        }
        do {
            let list = try await transport.devices()
            devices = list.devices
            current = list.current
            error = nil
        } catch {
            self.error = "Couldn't load devices."
        }
    }

    func signIn() async {
        busy = true
        defer { busy = false }
        do {
            try await SyncController.shared.signIn()
            error = nil
        } catch let e as ASWebAuthenticationSessionErrorLike where e.isCancel {
            // Closed the sign-in sheet.
        } catch {
            self.error = "Couldn't sign in."
        }
    }

    func signOut() async {
        busy = true
        await SyncController.shared.signOut()
        busy = false
    }

    func revoke(_ device: HTTPSyncTransport.Device) async {
        guard let transport = SyncController.shared.transport() else { return }
        if device.id == current {
            await signOut()
            return
        }
        try? await transport.revoke(device.id)
        await load()
    }
}

/// Lets the model tell a cancelled sign-in from a failed one without importing
/// AuthenticationServices' error domain everywhere.
protocol ASWebAuthenticationSessionErrorLike: Error { var isCancel: Bool { get } }
extension NSError: ASWebAuthenticationSessionErrorLike {
    var isCancel: Bool { domain == "com.apple.AuthenticationServices.WebAuthenticationSession" && code == 1 }
}

struct SyncSettingsView: View {
    @State private var model = SyncSettingsModel()
    @State private var confirmRevoke: HTTPSyncTransport.Device?

    var body: some View {
        Form {
            Section {
                if model.signedIn {
                    LabeledContent("Server", value: model.server)
                    Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
                        .disabled(model.busy)
                } else {
                    Text("Sign in to keep your notes the same on all your devices.")
                        .foregroundStyle(.secondary)
                    Button("Sign In…") { Task { await model.signIn() } }
                        .disabled(model.busy)
                }
                if let error = model.error {
                    Text(error).foregroundStyle(.red)
                }
            } header: {
                Text("Sync")
            }
            if model.signedIn {
                Section {
                    ForEach(model.devices) { device in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                Text(device.id == model.current ? "This device"
                                     : "Last seen \(Date(timeIntervalSince1970: device.lastSeen / 1000).formatted(.relative(presentation: .named)))")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if device.id != model.current {
                                Button("Remove", role: .destructive) { confirmRevoke = device }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                } header: {
                    Text("Devices")
                } footer: {
                    Text("A removed device stops syncing right away. Its notes stay on it.")
                }
            }
        }
        .formStyle(.grouped)
        .task { await model.load() }
        .confirmationDialog(confirmRevoke.map { "Remove “\($0.name)”?" } ?? "", isPresented: Binding(
            get: { confirmRevoke != nil }, set: { if !$0 { confirmRevoke = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let d = confirmRevoke { Task { await model.revoke(d) } }
            }
        }
    }
}
