import AppKit
import BitKit

/// A markdown file on disk, as the viewer reads and writes it: its text, the
/// encoding and line endings it came in (an edit is written back the same way),
/// and the front matter that editing leaves out of the editor.
struct MarkdownFile {
    /// What the file holds, line endings as `\n`.
    var text: String
    var encoding: String.Encoding = .utf8
    var crlf = false
    /// A UTF-8 byte order mark: written back, so an edit changes only what was edited.
    var bom = false

    static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtxt", "mdtext"]

    /// The viewer opens markdown and any other plain text.
    static func opens(_ url: URL) -> Bool {
        url.isFileURL && (extensions.contains(url.pathExtension.lowercased()) || MarkdownImport.isImportable(url))
    }

    static func isMarkdown(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    static func read(_ url: URL) -> MarkdownFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var encoding = String.Encoding.utf8
        var text: String
        if let s = String(data: data, encoding: .utf8) {
            text = s
        } else if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16) {
            text = s
            encoding = .utf16
        } else if let s = String(data: data, encoding: .windowsCP1252) {
            text = s
            encoding = .windowsCP1252
        } else {
            return nil
        }
        let bom = text.hasPrefix("\u{FEFF}")
        if bom { text.removeFirst() }
        let crlf = text.contains("\r\n")
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return MarkdownFile(text: text, encoding: encoding, crlf: crlf, bom: bom && encoding == .utf8)
    }

    /// Writes `text` in place (not a replace: the file keeps its tags, dates and links).
    func write(_ text: String, to url: URL) throws {
        let out = (bom ? "\u{FEFF}" : "") + (crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text)
        guard let data = out.data(using: encoding, allowLossyConversion: false) ?? out.data(using: .utf8) else { return }
        try data.write(to: url)
    }

    /// The text split at the end of its front matter (and the blank lines after it):
    /// editing shows only the body, and the head is written back in front of it.
    /// `head + body` is always `text` exactly, so a save without an edit changes nothing.
    var frontMatterSplit: (head: String, body: String) {
        var lines = text.components(separatedBy: "\n")
        guard let close = ForeignMarkdown.frontMatterEnd(lines) else { return ("", text) }
        var end = close + 1
        while end < lines.count - 1, lines[end].trimmingCharacters(in: .whitespaces).isEmpty { end += 1 }
        let head = lines[..<end].joined(separator: "\n") + (end < lines.count ? "\n" : "")
        lines.removeSubrange(..<end)
        return (head, lines.joined(separator: "\n"))
    }
}

/// Calls `onChange` when a file changes on disk, through atomic saves (a new
/// file at the same path) and moves (`onMove` with where it went).
@MainActor
final class FileWatcher {
    private(set) var url: URL
    var onChange: (() -> Void)?
    var onMove: ((URL) -> Void)?
    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var debounce: DispatchWorkItem?
    private var retries = 0

    init(url: URL) {
        self.url = url
        arm()
    }

    /// Watching again (the window came to the front after the file was gone a while).
    func rearm() {
        retries = 0
        arm()
    }

    func stop() {
        debounce?.cancel()
        source?.cancel()
        source = nil
    }

    private func arm() {
        source?.cancel()
        source = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            // Mid atomic save, or deleted: look again a little later, for a while.
            guard retries < 20 else { return }
            retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.source == nil else { return }
                self.arm()
                if self.source != nil { self.changed() }
            }
            return
        }
        retries = 0
        self.fd = fd
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib, .link], queue: .main)
        s.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.fired() }
        }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }

    private func fired() {
        guard let events = source?.data else { return }
        guard events.contains(.delete) || events.contains(.rename) else { return changed() }
        // Where the old file went, read now (the descriptor still follows it).
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let movedTo = fcntl(fd, F_GETPATH, &buffer) != -1 ? URL(fileURLWithPath: String(cString: buffer)) : nil
        // An atomic save, or an editor's rename-to-backup save (vim, emacs), puts a new file at the
        // old path a moment later: only a path still empty then means the file itself moved.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            if !FileManager.default.fileExists(atPath: self.url.path), let moved = movedTo, moved.path != self.url.path,
               FileManager.default.fileExists(atPath: moved.path), !moved.path.contains("/.Trash/") {
                self.url = moved
                self.onMove?(moved)
            }
            self.arm()
            self.changed()
        }
    }

    /// Bursts of writes (an editor saving in pieces) read once.
    private func changed() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.onChange?() }
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }
}
