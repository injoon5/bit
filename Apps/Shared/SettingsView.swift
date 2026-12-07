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
/// UI in the app: no status, no "last synced". SwiftUI forms,
/// which the plan allows for Settings.
///
/// The Mac shows one pane at a time in its Settings window
/// (`SettingsPaneView`); the iPhone shows every section in one form (`SettingsView`).
/// Agents: tokens for the agent API, only when signed in to a server
/// (a Mac pane; on the iPhone a row that opens the list).
@MainActor @Observable
final class SettingsModel {
    var signedIn = SyncController.shared.isSignedIn
    /// Local only, paired with another device.
    var paired = SyncController.shared.localVault != nil
    /// The server's protocol while it is too old for this build.
    var serverTooOld = SyncController.shared.serverTooOld
    /// Signed in: how the server signs devices in (a setup-code server has a recovery code).
    var serverAuth: ServerInfo.Auth?
    /// Signed out: how the server at the typed address signs devices in, once it answered.
    var addressAuth: ServerInfo.Auth?
    /// The vault database's bytes.
    var vaultSize: Int?
    /// A recovery code to show once (after a setup or recovery code).
    var recovery: String?
    /// Nearby devices connected now (Local only).
    var nearby: [String] = []
    var devices: [HTTPSyncTransport.Device] = []
    var current: String?
    var busy = false
    var error: String?
    var agents: [HTTPSyncTransport.AgentToken] = []
    var agentsError: String?

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: SyncController.accountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.signedIn = SyncController.shared.isSignedIn
                self.paired = SyncController.shared.localVault != nil
                Task { await self.load() }
            }
        })
        observers.append(center.addObserver(forName: SyncController.statusChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.serverTooOld = SyncController.shared.serverTooOld }
        })
        observers.append(center.addObserver(forName: PeerController.peersChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadNearby() }
        })
        loadNearby()
    }

    isolated deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    var server: String {
        guard let url = SyncController.serverURL else { return "" }
        return (url.host() ?? url.absoluteString) + (url.port.map { ":\($0)" } ?? "")
    }

    /// The address field's starting text: a test server from `-BitServer`, else the server this
    /// device last signed in to, else empty.
    var suggestedAddress: String {
        (LaunchOptions.current.server ?? App.store.meta(SyncController.serverKey).flatMap(URL.init(string:)))?.absoluteString ?? ""
    }

    private func loadNearby() {
        nearby = PeerController.shared.peers.map { PeerController.shared.name(of: $0) }
    }

    func load() async {
        serverTooOld = SyncController.shared.serverTooOld
        guard let transport = SyncController.shared.transport() else {
            devices = []
            agents = []
            serverAuth = nil
            vaultSize = nil
            return
        }
        if let info = try? await transport.serverInfo() {
            serverAuth = info.auth
            vaultSize = try? await transport.vaultSize()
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
    var mcpURL: String { SyncController.serverURL?.appendingPathComponent("mcp").absoluteString ?? "" }

    /// Self-hosted: the address and a setup or recovery code (or nothing, behind Access).
    func connect(address: String, code: String) async {
        guard let server = SyncController.serverAddress(address) else {
            error = SetupError.notAnAddress.errorDescription
            return
        }
        busy = true
        defer { busy = false }
        do {
            recovery = try await SyncController.shared.connect(server: server, code: code)
            error = nil
        } catch ASWebAuthenticationSessionError.canceledLogin {
            // Closed the sign-in sheet.
        } catch {
            show(error, server: server)
        }
    }

    /// The typed address's sign-in (Access: a Sign In button, no code), once it answers.
    func probe(_ address: String) async {
        addressAuth = nil
        guard let server = SyncController.serverAddress(address) else { return }
        addressAuth = try? await HTTPSyncTransport.serverInfo(base: server).auth
    }

    /// A pairing link from another device (scanned or pasted). Returns whether it worked.
    func join(_ link: PairingLink) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            recovery = try await SyncController.shared.join(link)
            error = nil
            return true
        } catch {
            if case .server(let server, _) = link { show(error, server: server) } else { show(error, server: nil) }
        }
        return false
    }

    /// An error in words that say what went wrong; a recovery code a failed join got is still shown.
    private func show(_ error: any Error, server: URL?) {
        switch error {
        case let e as VaultMove.JoinFailed:
            recovery = e.recovery
            self.error = e.errorDescription
        case let e as SetupError:
            self.error = e.errorDescription
        case let e as SetupServerError:
            self.error = e.errorDescription
        case let e as HTTPSyncTransport.RedeemError:
            self.error = e.message
        case SyncError.server(let status):
            self.error = "The server answered \(status). Try again later."
        default:
            self.error = "Couldn’t reach \(server?.host() ?? "the server"). Check the address and your connection."
        }
    }

    /// Add Device: a pairing link for the QR code (a server's pairing code, or the local vault's secret).
    func pairingLink() async throws -> (link: PairingLink, expires: Date?) {
        if signedIn {
            guard let transport = SyncController.shared.transport() else { throw SyncError.unauthorized }
            let pair = try await transport.pairCode()
            return (.server(transport.base, code: pair.code), Date(timeIntervalSince1970: pair.expiresAt / 1000))
        }
        return (SyncController.shared.localPairingLink(), nil)
    }

    /// Add Device closed.
    func endPairing() {
        SyncController.shared.endLocalOffer()
    }

    /// A new recovery code (setup-code servers); the old one stops working.
    func newRecoveryCode() async {
        guard let transport = SyncController.shared.transport() else { return }
        busy = true
        defer { busy = false }
        do {
            recovery = try await transport.newRecoveryCode()
            error = nil
        } catch {
            show(error, server: SyncController.serverURL)
        }
    }

    /// The same server at another address. Returns whether it worked.
    func changeAddress(_ address: String) async -> Bool {
        guard let server = SyncController.serverAddress(address) else {
            error = SetupError.notAnAddress.errorDescription
            return false
        }
        busy = true
        defer { busy = false }
        do {
            try await SyncController.shared.changeAddress(to: server)
            error = nil
            return true
        } catch {
            show(error, server: server)
            return false
        }
    }

    /// Signing out of the last device on a setup-code server: only the recovery code gets back in.
    var signOutIsLast: Bool { serverAuth == .setup && devices.count <= 1 }

    func leaveLocal() {
        SyncController.shared.leaveLocalVault()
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
            // The Mac's General ▸ Pages.
            PageDefaultsSection()
            JournalSettingsSection(onEditTemplate: onEditTemplate)
            SyncSettingsSections(model: model)
            if model.signedIn {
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
            #if os(iOS)
            Section {
                NavigationLink(Acknowledgements.title) {
                    AcknowledgementsView()
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(Acknowledgements.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            #endif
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

/// Journal: week start, the language of new daily notes' titles, the template.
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
/// Mac ▸ General: the `bit` command for scripts and agents.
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

/// Sync: Local only or Self-hosted, then this vault's devices.
///
/// - **Local only**: Add Device shows a QR code whose secret pairs the two
///   devices over Nearby; Scan Pairing Code (iPhone) or Paste Pairing Link
///   (Mac) joins one.
/// - **Self-hosted**: the server's address and its setup or recovery code (a
///   server behind Cloudflare Access: no code, its web sign-in). Signed in:
///   the server, its vault size, Add Device, Sign Out, then Devices.
struct SyncSettingsSections: View {
    let model: SettingsModel
    @State private var confirmRevoke: HTTPSyncTransport.Device?
    /// The mode the picker shows; it becomes real once connected or signed out.
    @State private var picked: SyncMode?
    @State private var address = ""
    @State private var code = ""
    @State private var addingDevice = false
    @State private var joining = false
    @State private var confirmLeave = false
    @State private var confirmSignOut = false
    @State private var confirmRecovery = false
    @State private var changingAddress = false

    private var mode: SyncMode { picked ?? (model.signedIn ? .selfHosted : .localOnly) }

    /// The vault database's size; near the free plan's 1 GB per Durable Object, a note.
    private static let freePlanLimit = 1_000_000_000

    var body: some View {
        Section {
            Picker("Mode", selection: Binding(get: { mode }, set: { picked = $0; model.error = nil })) {
                Text("Local only").tag(SyncMode.localOnly)
                Text("Self-hosted").tag(SyncMode.selfHosted)
            }
            // On this one row: on the Section, a Form copies the sheet onto every row (iOS then dismissed Settings).
            .sheet(isPresented: Binding(get: { model.recovery != nil }, set: { if !$0 { model.recovery = nil } })) {
                RecoveryCodeSheet(code: model.recovery ?? "", server: model.server)
            }
            switch mode {
            case .localOnly: localRows
            case .selfHosted: serverRows
            }
            if let error = model.error {
                Text(error).foregroundStyle(.red)
            }
        } header: {
            Text("Sync")
        } footer: {
            footer
        }
        .onChange(of: model.signedIn) { picked = nil }
        .onChange(of: model.paired) { if model.paired { picked = nil } }
        .onAppear { if address.isEmpty { address = model.suggestedAddress } }
        if mode == .selfHosted && model.signedIn {
            devicesSection
        }
    }

    // MARK: Local only

    @ViewBuilder private var localRows: some View {
        if model.signedIn {
            LabeledContent("Server", value: model.server)
            LabeledContent("Switch to Local only") { signOutButton }
        } else {
            if model.paired {
                LabeledContent("Nearby", value: model.nearby.isEmpty ? "No device nearby" : model.nearby.formatted(.list(type: .and)))
            }
            addDeviceRow
            joinRow
            if model.paired {
                LabeledContent("") {
                    Button("Stop Syncing Nearby…", role: .destructive) { confirmLeave = true }
                        .confirmationDialog("Stop syncing nearby on this device?", isPresented: $confirmLeave, titleVisibility: .visible) {
                            Button("Stop Syncing", role: .destructive) { model.leaveLocal() }
                        } message: {
                            Text("Your notes stay on this device. To sync again, pair it with Add Device.")
                        }
                }
            }
        }
    }

    // MARK: Self-hosted

    @ViewBuilder private var serverRows: some View {
        if model.signedIn {
            LabeledContent("Server", value: model.server)
            if let old = model.serverTooOld {
                Text("This server is too old for this version of bit (protocol \(old)). Syncing is paused, and your edits wait on this device until you update the server.")
                    .foregroundStyle(.red)
            }
            if let size = model.vaultSize {
                LabeledContent("Vault size", value: size.formatted(.byteCount(style: .file)))
            }
            addDeviceRow
            changeAddressRow
            if model.serverAuth == .setup { recoveryRow }
            LabeledContent("") { signOutButton }
        } else {
            TextField("Address", text: $address, prompt: Text("bit-server.you.workers.dev"))
                .textContentType(.URL)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .task(id: address) {
                    // Once typing pauses: a server behind Access signs in with its page, no code.
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    await model.probe(address)
                }
            if model.addressAuth != .access {
                TextField("Code", text: $code, prompt: Text("Setup or recovery code"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
            }
            LabeledContent("") {
                Button(model.addressAuth == .access ? "Sign In…" : "Connect") {
                    Task {
                        await model.connect(address: address, code: model.addressAuth == .access ? "" : code)
                        if model.signedIn { code = "" }
                    }
                }
                .disabled(model.busy || address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            joinRow
        }
    }

    /// Sign Out, after a confirmation (on its own button: on the Section, a Form copies the dialog onto every row).
    private var signOutButton: some View {
        Button("Sign Out…", role: .destructive) { confirmSignOut = true }
            .disabled(model.busy)
            .confirmationDialog("Sign out of \(model.server)?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
            } message: {
                Text(model.signOutIsLast
                     ? "Your notes stay on this device. This is the only device signed in to this server: to sign in again, you’ll need your recovery code."
                     : "Your notes stay on this device. To sync again, sign in again or add it from another device.")
            }
    }

    private var changeAddressRow: some View {
        LabeledContent("") {
            Button("Change Address…") { changingAddress = true }
                .disabled(model.busy)
        }
        .sheet(isPresented: $changingAddress) { ChangeAddressSheet(model: model) }
    }

    private var recoveryRow: some View {
        LabeledContent("") {
            Button("New Recovery Code…") { confirmRecovery = true }
                .disabled(model.busy)
                .confirmationDialog("Make a new recovery code?", isPresented: $confirmRecovery, titleVisibility: .visible) {
                    Button("New Recovery Code") { Task { await model.newRecoveryCode() } }
                } message: {
                    Text("The recovery code you have now stops working.")
                }
        }
    }

    // MARK: Rows with sheets (each on its own row: on a Section, a Form copies it onto every row)

    private var addDeviceRow: some View {
        LabeledContent(model.signedIn || model.paired ? "" : "Pair") {
            Button("Add Device…") { addingDevice = true }
        }
        .sheet(isPresented: $addingDevice, onDismiss: { model.endPairing() }) { AddDeviceSheet(model: model) }
    }

    private var joinRow: some View {
        LabeledContent("") {
            #if os(iOS)
            Button("Scan Pairing Code…") { joining = true }
            #else
            Button("Paste Pairing Link…") { joining = true }
            #endif
        }
        .sheet(isPresented: $joining) { JoinSheet(model: model) }
    }

    @ViewBuilder private var footer: some View {
        switch mode {
        case .localOnly:
            if model.signedIn {
                Text("Signing out keeps your notes on this device. Pair other devices again to sync them nearby.")
            } else if model.paired {
                Text("Paired devices sync directly when they’re near each other, with no server. Anyone with the pairing code can sync with your notes.")
            } else {
                Text("Your notes stay on this device. Pair another device with a QR code to sync with it nearby, with no server.")
            }
        case .selfHosted:
            if !model.signedIn {
                Text("Open your server’s address in a browser to see its setup code. Lost every device? Use your recovery code. A server behind Cloudflare Access signs in with its own page: leave the code empty."
                     + (model.paired ? " Connecting uploads every note on this device and ends Local only pairing." : ""))
            } else if let size = model.vaultSize, size > Self.freePlanLimit * 8 / 10 {
                Text("The vault is close to the 1 GB a vault database can hold on Cloudflare’s free plan. Writes fail past it.")
            }
        }
    }

    private var devicesSection: some View {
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

/// Agents: this account's agent tokens (name, access, last used), a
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
                            Pasteboard.copy(minted.token, secret: true)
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
}
