import SwiftUI
import AuthenticationServices
import BitKit
import BitTextKit

/// Settings: the journal (week start, daily note titles, the template), Sync
/// (sign in or out) and this account's devices (list, revoke), plus on the
/// Mac the font and width of pages that don't pick their own. The only sync
/// UI in the app (PLAN §0.3): no status, no "last synced". SwiftUI forms,
/// which the plan allows for Settings.
///
/// The Mac shows one pane at a time in its Settings window
/// (`SettingsPaneView`); the iPhone shows every section in one form (`SettingsView`).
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

/// The Mac's Settings panes, in toolbar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, journal, sync
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .journal: "Journal"
        case .sync: "Sync"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .journal: "calendar"
        case .sync: "arrow.triangle.2.circlepath"
        }
    }
}

/// iPhone: every section in one form.
struct SettingsView: View {
    /// Edit Daily Template: each app closes Settings its own way and opens the template.
    let onEditTemplate: () -> Void
    @State private var model = SettingsModel()

    var body: some View {
        Form {
            JournalSettingsSection(onEditTemplate: onEditTemplate)
            SyncSettingsSections(model: model)
        }
        .formStyle(.grouped)
        .task { await model.load() }
    }
}

/// Mac: one pane of the Settings window, a grouped form sized to its content.
struct SettingsPaneView: View {
    let pane: SettingsPane
    let onEditTemplate: () -> Void
    @State private var model = SettingsModel()

    var body: some View {
        Form {
            switch pane {
            case .general:
                PageDefaultsSection()
                #if os(macOS)
                CommandLineSection()
                #endif
            case .journal: JournalSettingsSection(onEditTemplate: onEditTemplate)
            case .sync: SyncSettingsSections(model: model)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .task { if pane == .sync { await model.load() } }
    }
}

/// Journal: week start, the language of new daily notes' titles (PLAN §8), the template.
struct JournalSettingsSection: View {
    let onEditTemplate: () -> Void
    @AppStorage(JournalSettings.weekStartKey) private var weekStart = JournalSettings.monday
    @AppStorage(DailyNotes.titleLanguageKey) private var titleLanguage = ""

    var body: some View {
        Section {
            Picker("Week starts on", selection: $weekStart) {
                Text("Monday").tag(JournalSettings.monday)
                Text("Sunday").tag(JournalSettings.sunday)
            }
            Picker("Daily note titles", selection: $titleLanguage) {
                Text("System Language").tag("")
                Text("English").tag("en")
                Text("한국어").tag("ko")
            }
            LabeledContent("Template") {
                Button("Edit Daily Template…", action: onEditTemplate)
            }
        } header: {
            Text("Journal")
        } footer: {
            Text("Every new daily note starts from the template. Its title is written in the language you pick; notes you already have keep theirs.")
        }
    }
}

/// Mac ▸ General: the font and width of pages that don't pick their own (Aa).
struct PageDefaultsSection: View {
    @AppStorage(PageDefaults.fontKey) private var font = PageFont.sfPro.rawValue
    @AppStorage(PageDefaults.widthKey) private var width = PageWidth.standard.rawValue

    var body: some View {
        Section {
            Picker("Font", selection: $font) {
                ForEach(PageFont.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            Picker("Width", selection: $width) {
                ForEach(PageWidth.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
        } header: {
            Text("Pages")
        } footer: {
            Text("For pages without a font or width of their own. A page's Aa settings always win.")
        }
    }
}

#if os(macOS)
/// Mac ▸ General: the `bit` command for scripts and agents (M8-1).
struct CommandLineSection: View {
    var body: some View {
        Section {
            LabeledContent("Command line") {
                Button("Install Command Line Tool…") {
                    CommandLineInstall.run(window: NSApp.keyWindow)
                }
            }
        } footer: {
            Text("Scripts and agents read and write your notes with “bit” and “bit mcp”. Their changes sync like yours and can be reverted.")
        }
    }
}
#endif

/// Sync: sign in or out, then this account's devices.
struct SyncSettingsSections: View {
    let model: SettingsModel
    @State private var confirmRevoke: HTTPSyncTransport.Device?

    var body: some View {
        Section {
            if model.signedIn {
                LabeledContent("Server", value: model.server)
                LabeledContent("Account") {
                    Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
                        .disabled(model.busy)
                }
            } else {
                LabeledContent("Not signed in") {
                    Button("Sign In…") { Task { await model.signIn() } }
                        .disabled(model.busy)
                }
            }
            if let error = model.error {
                Text(error).foregroundStyle(.red)
            }
        } header: {
            Text("Sync")
        } footer: {
            if !model.signedIn { Text("Sign in to keep your notes the same on all your devices.") }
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
            .confirmationDialog(confirmRevoke.map { "Remove “\($0.name)”?" } ?? "", isPresented: Binding(
                get: { confirmRevoke != nil }, set: { if !$0 { confirmRevoke = nil } }), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let d = confirmRevoke { Task { await model.revoke(d) } }
                }
            }
        }
    }
}
