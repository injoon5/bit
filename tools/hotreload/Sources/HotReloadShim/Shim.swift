import Foundation
import InjectionLite

/// Called once from HotReloadBoot's load-time constructor.
@_cdecl("bit_hotreload_start")
public func bitHotReloadStart() {
    HotReloadShim.shared.start()
}

/// Turns InjectionLite's progress into one JSON line per event in a host file
/// (`BIT_HOTRELOAD_LOG`, read by wait.py) and a `BitHotReloadEvent`
/// notification (the app's status pill):
///
///     {"event":"watching","dirs":"…"}               file watcher up (run.sh then warms it up)
///     {"event":"compiling","file":"X.swift"}
///     {"event":"compiled","file":"X.swift","ms":…}
///     {"event":"reloaded","file":"X.swift","ms":…,"compileMs":…,"classes":…}
///     {"event":"failed","file":"X.swift","errors":["/path/X.swift:12:5: error: …"]}
///
/// Every line also has `t` (seconds since 1970, the host's clock). Events are
/// written from `DispatchQueue.main.async`, where InjectionLite does its own
/// work on iOS, so "reloaded" lands after the app has refreshed its screens.
/// Compile errors only reach stdout, so stdout goes through a pipe that this
/// reads (and copies on to the original stdout and `BIT_HOTRELOAD_STDOUT`).
final class HotReloadShim: @unchecked Sendable {
    static let shared = HotReloadShim()

    private var eventFD: Int32 = -1
    private var copyFD: Int32 = -1
    private var originalStdout: Int32 = -1
    private var teeing = false

    // Main thread only.
    private var file = ""
    private var compileStart = 0.0
    private var compileMs = 0.0

    // Shared with the stdout reader thread, under `lock`.
    private let lock = NSLock()
    private var errors: [String] = []
    private var syncSent = 0
    private var syncSeen = 0
    private let synced = DispatchSemaphore(value: 0)

    private static let errorLine = try! NSRegularExpression(pattern: #"^(/.+?):(\d+):(\d+): error: (.*)$"#)

    func start() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BIT_HOTRELOAD_LOG"] else { return }
        eventFD = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        if let copy = env["BIT_HOTRELOAD_STDOUT"] { copyFD = open(copy, O_WRONLY | O_APPEND | O_CREAT, 0o644) }
        teeStdout()
        Recompiler.onCompilationEvent = { [self] name, status, detail in compilation(name, status, detail) }
        NotificationCenter.default.addObserver(forName: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"),
                                               object: nil, queue: nil) { [self] note in
            reloaded(classes: (note.object as? [Any])?.count ?? 0)
        }
    }

    // MARK: Events

    /// InjectionLite's hook, on the main thread.
    private func compilation(_ name: String, _ status: String, _ detail: String?) {
        switch status {
        case "compiling":
            file = name
            compileStart = Date.timeIntervalSinceReferenceDate
            lock.withLock { errors.removeAll() }
            emit(["event": "compiling", "file": name])
        case "compiled":
            compileMs = (Date.timeIntervalSinceReferenceDate - compileStart) * 1000
            emit(["event": "compiled", "file": name, "ms": Int(compileMs)])
        case "failed":
            let found = drainErrors()
            emit(["event": "failed", "file": name, "errors": found.isEmpty ? [detail ?? "compilation failed"] : found])
        default:
            emit(["event": status, "file": name, "detail": detail ?? ""])
        }
    }

    /// After InjectionLite has patched the new code in and swept (main thread).
    private func reloaded(classes: Int) {
        let total = (Date.timeIntervalSinceReferenceDate - compileStart) * 1000
        emit(["event": "reloaded", "file": file, "ms": Int(total), "compileMs": Int(compileMs), "classes": classes])
    }

    private func emit(_ fields: [String: Any]) {
        var event = fields
        event["t"] = Date().timeIntervalSince1970
        DispatchQueue.main.async { [self] in
            if eventFD >= 0, var line = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) {
                line.append(10)
                line.withUnsafeBytes { _ = write(eventFD, $0.baseAddress, $0.count) }
            }
            NotificationCenter.default.post(name: Notification.Name("BitHotReloadEvent"), object: nil, userInfo: event)
        }
    }

    // MARK: Stdout

    private func teeStdout() {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return }
        originalStdout = dup(STDOUT_FILENO)
        setvbuf(stdout, nil, _IOLBF, 0)
        dup2(fds[1], STDOUT_FILENO)
        close(fds[1])
        teeing = true
        let readFD = fds[0]
        let thread = Thread { [self] in readLoop(readFD) }
        thread.name = "bit-hotreload-stdout"
        thread.start()
    }

    /// Waits until the reader has seen everything printed so far, then takes
    /// the error lines it collected (InjectionLite prints them just before
    /// reporting "failed").
    private func drainErrors() -> [String] {
        guard teeing else { return [] }
        fflush(stdout)
        let token = lock.withLock { syncSent += 1; return syncSent }
        let marker = Array("\u{1}sync \(token)\n".utf8)
        _ = marker.withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, $0.count) }
        let deadline = DispatchTime.now() + 0.5
        while lock.withLock({ syncSeen < token }) {
            if synced.wait(timeout: deadline) == .timedOut { break }
        }
        return lock.withLock { defer { errors.removeAll() }; return errors }
    }

    private func readLoop(_ fd: Int32) {
        var pending: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { return }
            pending.append(contentsOf: buffer[0..<count])
            while let newline = pending.firstIndex(of: 10) {
                let line = Array(pending[..<newline])
                pending.removeFirst(newline + 1)
                handle(line)
            }
        }
    }

    private func handle(_ bytes: [UInt8]) {
        if bytes.first == 1 {
            let token = Int(String(decoding: bytes.dropFirst(6), as: UTF8.self)) ?? 0
            lock.withLock { syncSeen = max(syncSeen, token) }
            synced.signal()
            return
        }
        let out = bytes + [10]
        out.withUnsafeBytes { raw in
            if originalStdout >= 0 { _ = write(originalStdout, raw.baseAddress, raw.count) }
            if copyFD >= 0 { _ = write(copyFD, raw.baseAddress, raw.count) }
        }
        let text = String(decoding: bytes, as: UTF8.self)
        let range = NSRange(text.startIndex..., in: text)
        if Self.errorLine.firstMatch(in: text, range: range) != nil {
            lock.withLock { if errors.count < 20 { errors.append(text) } }
        } else if let watching = text.range(of: "Watching for source changes under ") {
            emit(["event": "watching", "dirs": String(text[watching.upperBound...])])
        } else if let found = text.range(of: "Could not locate command for ") {
            let full = text[found.upperBound...].components(separatedBy: ". Try").first ?? ""
            emit(["event": "failed", "file": URL(fileURLWithPath: full).lastPathComponent, "path": full,
                  "errors": ["\(full): not in the last hot reload build (is it in the iPhone app? otherwise rerun tools/hotreload/run.sh)"]])
        } else if text.contains("Linking failed") || text.contains("Valid object path not found") {
            let reason = text.contains("Linking failed")
                ? "linking failed (see build/hotreload/app.log); rerun tools/hotreload/run.sh"
                : "not in the last hot reload build (is it in the iPhone app? otherwise rerun tools/hotreload/run.sh)"
            DispatchQueue.main.async { [self] in
                emit(["event": "failed", "file": file, "errors": ["\(file): \(reason)"]])
            }
        }
    }
}
