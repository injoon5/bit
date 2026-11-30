import AppKit

/// Settings ▸ General ▸ Install Command Line Tool… (M8-1): links the `bit`
/// tool inside the app (`Contents/Helpers/bit`) into a folder you pick, by
/// default `~/.local/bin` (or `/usr/local/bin` when it's yours to write).
enum CommandLineInstall {
    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/bit") }

    static func run(window: NSWindow?) {
        let fm = FileManager.default
        let local = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true)
        let usr = URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = fm.fileExists(atPath: local.path) ? local : fm.isWritableFile(atPath: usr.path) ? usr : fm.homeDirectoryForCurrentUser
        panel.prompt = "Install"
        panel.message = "Choose a folder on your PATH for the bit command, such as ~/.local/bin."
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let folder = panel.url else { return }
            install(in: folder, window: window)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    private static func install(in folder: URL, window: NSWindow?) {
        let fm = FileManager.default
        let link = folder.appendingPathComponent("bit")
        let alert = NSAlert()
        do {
            if let kind = try? fm.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType {
                guard kind == .typeSymbolicLink else {
                    alert.messageText = "There's already a file named “bit” in \(folder.lastPathComponent)."
                    alert.informativeText = "Move it away, or choose another folder."
                    show(alert, window)
                    return
                }
                try fm.removeItem(at: link)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: helper)
            alert.messageText = "The bit command is installed."
            alert.informativeText = "\(link.path) runs this copy of bit. Try “bit search <words>” in Terminal, or add “bit mcp” to an agent as an MCP server."
        } catch {
            alert.messageText = "The bit command couldn't be installed."
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
        }
        show(alert, window)
    }

    private static func show(_ alert: NSAlert, _ window: NSWindow?) {
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}
