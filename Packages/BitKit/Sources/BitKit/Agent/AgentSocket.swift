#if os(macOS)
import Foundation
import CryptoKit
import Synchronization

/// The Mac app's agent socket (M8-1): a Unix socket next to the store, mode
/// 0600, newline-delimited JSON-RPC (`AgentRPC`). Event-driven (kqueue via
/// dispatch sources): idle, it costs nothing.
public enum AgentSocket {

    /// Where a store's socket lives. The default store's is
    /// `~/Library/Application Support/bit/agent.sock`; any other store's sits
    /// next to its database (`<database>.sock`), so a scratch store never
    /// answers for your notes. A path too long for a socket (104 bytes) moves
    /// to the per-user temporary folder, named by the database's path.
    public static func url(forDatabase database: URL) -> URL {
        let db = canonical(database)
        if db.path == canonical(Store.defaultURL).path {
            return db.deletingLastPathComponent().appendingPathComponent("agent.sock")
        }
        let next = URL(fileURLWithPath: db.path + ".sock")
        if next.path.utf8.count < maxPath { return next }
        let hash = SHA256.hash(data: Data(db.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bit-agent-\(hash).sock")
    }

    /// The same path for the same file whoever asks (the app or the tool,
    /// before or after the database exists): its folder's real path.
    static func canonical(_ url: URL) -> URL {
        let u = url.standardizedFileURL
        let dir = u.deletingLastPathComponent().path
        guard let real = realpath(dir, nil) else { return u }
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real)).appendingPathComponent(u.lastPathComponent)
    }

    /// `sun_path` holds 104 bytes with its terminating zero.
    static let maxPath = 104

    public enum Failure: Error, CustomStringConvertible {
        case pathTooLong(String)
        case inUse(String)
        case system(String, Int32)

        public var description: String {
            switch self {
            case .pathTooLong(let p): "The socket path is too long: \(p)"
            case .inUse(let p): "Another bit is already answering at \(p)"
            case .system(let what, let e): "\(what): \(String(cString: strerror(e)))"
            }
        }
    }

    static func address(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < maxPath else { throw Failure.pathTooLong(path) }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    /// A connected socket to `path`, or nil when nothing listens there.
    static func connect(_ path: String) -> Int32? {
        guard var addr = try? address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        if ok != 0 { close(fd); return nil }
        return fd
    }
}

// MARK: - Server

/// Listens on a store's socket and answers each line with `handler`.
public final class AgentSocketServer: @unchecked Sendable {
    public typealias Handler = @Sendable (Data, AgentRPC.Session) async -> Data?

    public let path: String
    private let handler: Handler
    private let queue = DispatchQueue(label: "bit.agent.socket")
    // Touched on `queue` only.
    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var inode: ino_t = 0

    public init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    /// Binds (mode 0600) and starts accepting. A socket file nobody answers
    /// on (a crash) is replaced; one somebody answers on is not.
    public func start() throws {
        try queue.sync {
            if FileManager.default.fileExists(atPath: path) {
                if let fd = AgentSocket.connect(path) { close(fd); throw AgentSocket.Failure.inUse(path) }
                unlink(path)
            }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw AgentSocket.Failure.system("socket", errno) }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            // Bound under a temporary name, made 0600, then renamed into place:
            // the socket is never reachable with looser permissions.
            let temp = (path as NSString).deletingLastPathComponent + "/.bit-\(getpid()).sock"
            unlink(temp)
            do {
                var addr = try AgentSocket.address(temp)
                _ = try AgentSocket.address(path)
                let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
                guard bound == 0 else { throw AgentSocket.Failure.system("bind \(temp)", errno) }
                guard chmod(temp, 0o600) == 0 else { throw AgentSocket.Failure.system("chmod", errno) }
                guard rename(temp, path) == 0 else { throw AgentSocket.Failure.system("rename to \(path)", errno) }
                guard listen(fd, 16) == 0 else { throw AgentSocket.Failure.system("listen", errno) }
            } catch {
                close(fd)
                unlink(temp)
                throw error
            }
            var st = stat()
            if stat(path, &st) == 0 { inode = st.st_ino }
            listener = fd
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptAll() }
            source.resume()
            acceptSource = source
        }
    }

    /// Stops listening, closes every connection and removes the socket file
    /// (if it is still ours).
    public func stop() {
        queue.sync {
            acceptSource?.cancel()
            acceptSource = nil
            if listener >= 0 { close(listener); listener = -1 }
            for c in connections.values { c.close() }
            connections.removeAll()
            var st = stat()
            if stat(path, &st) == 0, st.st_ino == inode { unlink(path) }
        }
    }

    private func acceptAll() {
        while true {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { return }
            // Only this user's processes (the file's mode says so too).
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { Darwin.close(fd); continue }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            let c = Connection(fd: fd, handler: handler, queue: queue) { [weak self] c in self?.connections.removeValue(forKey: ObjectIdentifier(c)) }
            connections[ObjectIdentifier(c)] = c
            c.start()
        }
    }

    /// One client: reads lines, answers them in order.
    final class Connection: @unchecked Sendable {
        let fd: Int32
        let handler: Handler
        let queue: DispatchQueue
        let session = AgentRPC.Session()
        let onClose: (Connection) -> Void
        private var source: DispatchSourceRead?
        private var buffer = Data()
        private var closed = false
        private let lines: AsyncStream<Data>
        private let feed: AsyncStream<Data>.Continuation
        private var worker: Task<Void, Never>?
        /// The biggest request a line may be (an import with attachments).
        static let maxLine = 256 * 1024 * 1024

        init(fd: Int32, handler: @escaping Handler, queue: DispatchQueue, onClose: @escaping (Connection) -> Void) {
            self.fd = fd
            self.handler = handler
            self.queue = queue
            self.onClose = onClose
            (lines, feed) = AsyncStream.makeStream(of: Data.self)
        }

        func start() {
            let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            s.setEventHandler { [weak self] in self?.readAvailable() }
            s.resume()
            source = s
            let lines = self.lines, handler = self.handler, session = self.session, fd = self.fd
            worker = Task.detached {
                for await line in lines {
                    guard let answer = await handler(line, session) else { continue }
                    Connection.writeAll(fd, answer)
                }
            }
        }

        private func readAvailable() {
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            let n = read(fd, &chunk, chunk.count)
            guard n > 0 else { close(); return }
            buffer.append(contentsOf: chunk[0..<n])
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer = Data(buffer[(nl + 1)...])
                if !line.allSatisfy({ $0 == 0x20 || $0 == 0x0D }) { feed.yield(Data(line)) }
            }
            if buffer.count > Self.maxLine { close() }
        }

        /// Writes all of `data`. An accepted socket is non-blocking (it inherits the listener's
        /// flag), so a full buffer waits for room instead of dropping the rest of a long answer.
        static func writeAll(_ fd: Int32, _ data: Data) {
            data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if n <= 0 {
                        if errno == EINTR { continue }
                        if errno == EAGAIN || errno == EWOULDBLOCK {
                            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                            if poll(&p, 1, 10_000) > 0, p.revents & Int16(POLLOUT) != 0 { continue }
                        }
                        return
                    }
                    offset += n
                }
            }
        }

        /// On the server's queue.
        func close() {
            guard !closed else { return }
            closed = true
            source?.cancel()
            feed.finish()
            // Let answers still being written finish before the descriptor goes.
            let fd = self.fd, worker = self.worker
            Task.detached { await worker?.value; Darwin.close(fd) }
            onClose(self)
        }
    }
}

// MARK: - Client

/// A blocking client for one connection (the `bit` tool).
public final class AgentSocketClient {
    private let fd: Int32
    private var buffer = Data()
    private var nextId = 1

    /// Nil when nothing answers at `path` (the app isn't running for that store).
    public init?(path: String) {
        guard let fd = AgentSocket.connect(path) else { return nil }
        self.fd = fd
    }

    deinit { close(fd) }

    /// One request: its result, or the tool's error.
    public func call(_ method: String, _ params: JSONValue) throws -> Result<JSONValue, Agent.Failure> {
        let id = nextId
        nextId += 1
        let request: JSONValue = .object(["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string(method), "params": params])
        AgentSocketServer.Connection.writeAll(fd, Data((request.encoded() + "\n").utf8))
        while true {
            guard let line = try readLine() else { throw AgentSocket.Failure.system("bit closed the connection", ECONNRESET) }
            guard let response = try? JSONDecoder().decode(JSONValue.self, from: line), response["id"]?.int == id else { continue }
            if let e = response["error"] {
                if let f = e["data"].flatMap(Agent.Failure.init(json:)) { return .failure(f) }
                return .failure(Agent.Failure(.invalid, e["message"]?.string ?? "error"))
            }
            return .success(response["result"] ?? .null)
        }
    }

    private func readLine() throws -> Data? {
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<nl])
                buffer = Data(buffer[(nl + 1)...])
                return line
            }
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            let n = read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }
}
#endif
