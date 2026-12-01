import BitKit
import Foundation

// vault-reset reset    --store <bit.sqlite> [--dry-run]
// vault-reset examples --store <bit.sqlite>
// vault-reset tree     --store <bit.sqlite>
//
// Opens a store through BitKit's `Store` and writes only through its API, so
// every change is an ordinary op the app syncs. The app must not be running on
// that store (one writer at a time): it refuses while the store's agent socket
// exists.

let usage = """
    usage: vault-reset reset --store <path> [--dry-run]
           vault-reset examples --store <path>
           vault-reset tree --store <path>
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage) }
guard let i = args.firstIndex(of: "--store"), i + 1 < args.count else { fail(usage) }
let storeURL = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
let dryRun = args.contains("--dry-run")

guard FileManager.default.fileExists(atPath: storeURL.path) else { fail("no store at \(storeURL.path)") }
let socket = AgentSocket.url(forDatabase: storeURL)
if FileManager.default.fileExists(atPath: socket.path) {
    fail("an app has this store open (\(socket.path) exists): quit it first")
}

let store: Store
do {
    store = dryRun || command == "tree" ? try Store(readOnlyURL: storeURL) : try Store(url: storeURL)
} catch {
    fail("can't open \(storeURL.path): \(error)")
}

switch command {
case "reset":
    try await VaultReset.run(store, dryRun: dryRun)
case "examples":
    if dryRun { fail("examples has no dry run: run it on a copy") }
    try await Examples.make(in: store)
    Tree.print(store)
case "tree":
    Tree.print(store)
default:
    fail(usage)
}
