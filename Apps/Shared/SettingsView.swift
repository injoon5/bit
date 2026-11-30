import SwiftUI
import AuthenticationServices
import BitKit
import BitTextKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Settings: the journal (week start, daily note titles, the template), Sync
/// (sign in or out) and this account's devices (list, revoke), plus on the
/// Mac the font and width of pages that don't pick their own. The only sync
/// UI in the app (PLAN §0.3): no status, no "last synced". SwiftUI forms,
/// which the plan allows for Settings.
///
/// The Mac shows one pane at a time in its Settings window
/// (`SettingsPaneView`); the iPhone shows every section in one form (`SettingsView`).
/// Agents (M8-3): tokens for the agent API, only when signed in to a server
/// that lists the feature (a Mac pane; on the iPhone a row that opens the list).
@MainActor @Observable
final class SettingsModel {
    var signedIn = SyncController.shared.isSignedIn
    var devices: [HTTPSyncTransport.Device] = []
    var current: String?
    var busy = false
    var error: String?
    /// Signed in, and the server has the agent API (`agents`).
    var agentsAvailable = false
    var agents: [HTTPSyncTransport.AgentToken] = []
    var agentsError: String?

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
            agents = []
            agentsAvailable = false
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
        await loadAgents()
    }

    func loadAgents() async {
        guard let transport = SyncController.shared.transport() else { return }
        if let features = try? await transport.features() { agentsAvailable = features.contains(HTTPSyncTransport.agentsFeature) }
        guard agentsAvailable else { return }
        do {
            agents = try await transport.agentTokens()
            agentsError = nil
        } catch {
            agentsError = "Couldn't load agent tokens."
        }
    }

    /// A new token; the secret is shown once (the server keeps only its hash).
    func mintAgent(name: String, scope: HTTPSyncTransport.AgentToken.Scope) async -> HTTPSyncTransport.MintedAgentToken? {
        guard let transport = SyncController.shared.transport() else { return nil }
        do {
            let minted = try await transport.mintAgentToken(name: name, scope: scope)
            agentsError = nil
            await loadAgents()
            return minted
        } catch {
            agentsError = "Couldn't make a token."
            return nil
        }
    }

    func revokeAgent(_ agent: HTTPSyncTransport.AgentToken) async {
        guard let transport = SyncController.shared.transport() else { return }
        do {
            try await transport.revokeAgentToken(agent.id)
        } catch {
            agentsError = "Couldn't revoke “\(agent.name)”."
        }
        await loadAgents()
    }

    /// The remote MCP endpoint for this server.
    var mcpURL: String { SyncController.serverURL.appendingPathComponent("mcp").absoluteString }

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
/// Agents is listed only when signed in to a server with the agent API (`SettingsWindowController`).
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, journal, sync, agents
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .journal: "Journal"
        case .sync: "Sync"
        case .agents: "Agents"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .journal: "calendar"
        case .sync: "arrow.triangle.2.circlepath"
        case .agents: "key"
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
            // The Mac's General ▸ Pages (parity-9).
            PageDefaultsSection()
            JournalSettingsSection(onEditTemplate: onEditTemplate)
            SyncSettingsSections(model: model)
            if model.signedIn && model.agentsAvailable {
                Section {
                    NavigationLink("Agents") {
                        Form { AgentsSettingsSection(model: model) }
                            .formStyle(.grouped)
                            .navigationTitle("Agents")
                            .task { await model.loadAgents() }
                    }
                } footer: {
                    Text("Tokens that let agents like Claude Code read and change your notes.")
                }
            }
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
            case .agents: AgentsSettingsSection(model: model)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .task { if pane == .sync || pane == .agents { await model.load() } }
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
                                // On its own button: on the Section, a Form copied the dialog onto every row.
                                .confirmationDialog("Remove “\(device.name)”?", isPresented: Binding(
                                    get: { confirmRevoke?.id == device.id }, set: { if !$0 { confirmRevoke = nil } }), titleVisibility: .visible) {
                                    Button("Remove", role: .destructive) { Task { await model.revoke(device) } }
                                }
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
}

/// Agents (M8-3): this account's agent tokens (name, access, last used), a
/// new one (shown once, with how to connect), revoke. An agent's edits sync
/// and merge like yours, and each keeps the text before it in the page's
/// history (Revert To).
struct AgentsSettingsSection: View {
    let model: SettingsModel
    @State private var confirmRevoke: HTTPSyncTransport.AgentToken?
    @State private var creating = false

    var body: some View {
        Section {
            ForEach(model.agents) { agent in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(agent.name)
                        Text(detail(agent))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Revoke", role: .destructive) { confirmRevoke = agent }
                        .buttonStyle(.borderless)
                        // On the button it confirms (iOS 27 points its popover at the view it hangs on).
                        .confirmationDialog("Revoke “\(agent.name)”?", isPresented: Binding(
                            get: { confirmRevoke?.id == agent.id }, set: { if !$0 { confirmRevoke = nil } }), titleVisibility: .visible) {
                            Button("Revoke", role: .destructive) { Task { await model.revokeAgent(agent) } }
                        } message: {
                            Text("Agents using this token can no longer reach your notes.")
                        }
                }
            }
            // The sheet hangs on this one row: on a Section, a Form copies it onto every row.
            LabeledContent(model.agents.isEmpty ? "No agent tokens" : "") {
                Button("New Agent Token…") { creating = true }
            }
            .sheet(isPresented: $creating) {
                NewAgentTokenSheet(model: model)
            }
            if let error = model.agentsError {
                Text(error).foregroundStyle(.red)
            }
        } header: {
            Text("Agents")
        } footer: {
            Text("An agent such as Claude Code uses a token to search, read and change your notes through bit’s MCP server. A revoked token stops working right away.")
        }
    }

    private func detail(_ agent: HTTPSyncTransport.AgentToken) -> String {
        let access = agent.scope == .write ? "Read and write" : "Read only"
        guard let used = agent.lastUsed else { return access + ", never used" }
        return access + ", used " + Date(timeIntervalSince1970: used / 1000).formatted(.relative(presentation: .named))
    }
}

/// New Agent Token…: a name and the access, then the token, once.
struct NewAgentTokenSheet: View {
    let model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var scope = HTTPSyncTransport.AgentToken.Scope.write
    @State private var minted: HTTPSyncTransport.MintedAgentToken?
    @State private var working = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                if let minted {
                    Section {
                        Text(minted.token)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                        Button(copied ? "Copied" : "Copy Token") {
                            copy(minted.token)
                            copied = true
                        }
                    } header: {
                        Text(minted.name)
                    } footer: {
                        Text("This is the only time the token is shown. Copy it now; if you lose it, make a new one.")
                    }
                    Section {
                        LabeledContent("MCP Server", value: model.mcpURL)
                        LabeledContent("Header", value: "Authorization: Bearer <token>")
                    } header: {
                        Text("Connect an Agent")
                    } footer: {
                        Text("Add bit to your agent as a remote MCP server (HTTP) with this address, and send the token in the Authorization header.")
                    }
                } else {
                    Section {
                        TextField("Name", text: $name, prompt: Text("Claude Code"))
                        Picker("Access", selection: $scope) {
                            Text("Read Only").tag(HTTPSyncTransport.AgentToken.Scope.read)
                            Text("Read and Write").tag(HTTPSyncTransport.AgentToken.Scope.write)
                        }
                    } footer: {
                        Text("Read and write lets the agent make and change pages. Every change it makes to a page keeps the earlier text in the page’s history.")
                    }
                    if let error = model.agentsError {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(minted == nil ? "New Agent Token" : "Agent Token")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if minted == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create") {
                            working = true
                            Task {
                                minted = await model.mintAgent(name: name.trimmingCharacters(in: .whitespacesAndNewlines), scope: scope)
                                working = false
                            }
                        }
                        .disabled(working || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        #if os(macOS)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    private func copy(_ s: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #else
        UIPasteboard.general.string = s
        #endif
    }
}
