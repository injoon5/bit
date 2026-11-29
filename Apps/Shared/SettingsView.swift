import SwiftUI
import AuthenticationServices
import BitKit

/// Settings: the journal's week start and template, then Sync (sign in or
/// out) and this account's devices (list, revoke). The only sync UI in the
/// app (PLAN §0.3): no status, no "last synced". A SwiftUI form, which the
/// plan allows for Settings.
@MainActor @Observable
final class SettingsModel {
    var signedIn = SyncController.shared.isSignedIn
    var devices: [HTTPSyncTransport.Device] = []
    var current: String?
    var busy = false
    var error: String?

    @ObservationIgnored private var accountObserver: NSObjectProtocol?

    init() {
        accountObserver = NotificationCenter.default.addObserver(forName: SyncController.accountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.signedIn = SyncController.shared.isSignedIn
                Task { await self.load() }
            }
        }
    }

    isolated deinit {
        if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) }
    }

    var server: String { SyncController.serverURL.host() ?? SyncController.serverURL.absoluteString }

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
        } catch ASWebAuthenticationSessionError.canceledLogin {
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

struct SettingsView: View {
    /// Edit Daily Template: each app closes Settings its own way and opens the template.
    let onEditTemplate: () -> Void
    @State private var model = SettingsModel()
    @State private var confirmRevoke: HTTPSyncTransport.Device?
    @AppStorage(JournalSettings.weekStartKey) private var weekStart = JournalSettings.monday

    var body: some View {
        Form {
            Section {
                Picker("Week starts on", selection: $weekStart) {
                    Text("Monday").tag(JournalSettings.monday)
                    Text("Sunday").tag(JournalSettings.sunday)
                }
                Button("Edit Daily Template…", action: onEditTemplate)
            } header: {
                Text("Journal")
            } footer: {
                Text("Every new daily note starts from the template.")
            }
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
