import AppKit
import BitKit

/// Where a tool call goes (M8-1): the running app's socket for its store;
/// when nothing answers there, reads open the database read-only, writes
/// start the app in the background (no window, no focus) and wait for it.
actor Backend {
    let agent: String
    let socket: String
    /// The store's database: given (`--database`, `BIT_DATABASE`) or the
    /// default. Nil when only a socket was given: then nothing is opened or started.
    let database: URL?
    private var client: AgentSocketClient?
    private var offline: AgentTools?
    private var greeted = false

    init(agent: String, socket: String?, database: URL?) {
        self.agent = agent
        if let socket {
            self.socket = socket
            self.database = database
        } else {
            let db = database ?? Store.defaultURL
            self.socket = AgentSocket.url(forDatabase: db).path
            self.database = db
        }
    }

    func call(_ tool: String, _ arguments: JSONValue) async throws(Agent.Failure) -> JSONValue {
        let writes = (Agent.tool(tool)?.writes ?? false) && arguments["dryRun"]?.bool != true
        if client == nil { client = AgentSocketClient(path: socket) }
        if client == nil {
            if writes {
                try await start()
            } else {
                return try await readOffline(tool, arguments)
            }
        }
        guard let client else { throw Agent.Failure(.invalid, "bit isn't answering at \(socket).") }
        do {
            if !greeted {
                _ = try client.call("hello", .object(["agent": .string(agent)])).get()
                greeted = true
            }
            return try client.call(tool, arguments).get()
        } catch let f as Agent.Failure {
            throw f
        } catch {
            self.client = nil
            greeted = false
            throw Agent.Failure(.invalid, "The connection to bit broke: \(error)")
        }
    }

    private func readOffline(_ tool: String, _ arguments: JSONValue) async throws(Agent.Failure) -> JSONValue {
        guard let database else { throw Agent.Failure(.invalid, "bit isn't running at \(socket).") }
        if offline == nil {
            guard FileManager.default.fileExists(atPath: database.path) else { throw Agent.Failure(.notFound, "No bit database at \(database.path).") }
            do {
                offline = AgentTools(store: try Store(readOnlyURL: database), readOnly: true)
            } catch {
                throw Agent.Failure(.invalid, "Can't read \(database.path): \(error)")
            }
        }
        return try await offline!.call(tool, arguments, agent: agent)
    }

    // MARK: - Starting the app

    /// The app this tool belongs to: `bit.app/Contents/Helpers/bit` (also
    /// through a symlink in `~/.local/bin`), else `BIT_APP`, else the one
    /// Launch Services knows.
    static func appURL() -> URL? {
        let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let bundle = me.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if bundle.pathExtension == "app", FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/MacOS/bit").path) { return bundle }
        if let env = ProcessInfo.processInfo.environment["BIT_APP"] { return URL(fileURLWithPath: env) }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.ij5.bit")
    }

    private func start() async throws(Agent.Failure) {
        guard let database else { throw Agent.Failure(.invalid, "bit isn't running at \(socket).") }
        guard let app = Self.appURL() else { throw Agent.Failure(.invalid, "Can't find bit.app to start it.") }
        let isDefault = database.standardizedFileURL.path == Store.defaultURL.standardizedFileURL.path
        if isDefault {
            // Your notes: a normal launch, hidden and not activated.
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            config.addsToRecentItems = false
            config.arguments = ["-BitBackground", "YES", "-BitNoWindow", "YES"]
            do { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config) } catch {
                throw Agent.Failure(.invalid, "Couldn't start bit: \(error.localizedDescription)")
            }
        } else {
            // Another store: its own process (Launch Services would hand the
            // request to a bit already running on your notes).
            try Self.spawn(app.appendingPathComponent("Contents/MacOS/bit").path, [
                "-BitDatabase", database.standardizedFileURL.path, "-BitBackground", "YES", "-BitNoWindow", "YES",
                "-ApplePersistenceIgnoreState", "YES",
            ])
        }
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let c = AgentSocketClient(path: socket) { client = c; return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw Agent.Failure(.invalid, "bit started but isn't answering at \(socket).")
    }

    /// Starts a process in its own session, its output to /dev/null (or `BIT_APP_LOG`).
    static func spawn(_ path: String, _ args: [String]) throws(Agent.Failure) {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        let log = ProcessInfo.processInfo.environment["BIT_APP_LOG"] ?? "/dev/null"
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        posix_spawn_file_actions_addopen(&actions, 2, log, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // Its own session, every signal back to its default and none blocked
        // (a shell may have started us with SIGTERM ignored; the app must still quit on it).
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attr, &all)
        posix_spawnattr_setsigmask(&attr, &none)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        let argv = ([path] + args).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, path, &actions, &attr, argv, environ)
        guard rc == 0 else { throw Agent.Failure(.invalid, "Couldn't start \(path): \(String(cString: strerror(rc)))") }
    }
}
