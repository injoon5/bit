// swift-tools-version: 6.2
import PackageDescription

// vault-reset: resets a vault to its journal days and "English", and adds the
// Examples showcase, through BitKit's own Store (the same calls the app makes).
let package = Package(
    name: "vault-reset",
    platforms: [.macOS("27.0")],
    dependencies: [.package(path: "../../Packages/BitKit")],
    targets: [
        .executableTarget(name: "vault-reset", dependencies: [.product(name: "BitKit", package: "BitKit")]),
    ],
    swiftLanguageModes: [.v6]
)
