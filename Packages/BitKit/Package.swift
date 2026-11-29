// swift-tools-version: 6.2
import PackageDescription

// BitKit: the platform-neutral core. Swift 6 language mode, *no* default
// isolation (everything is nonisolated unless it says otherwise) and Sendable
// value types, so it can run on any actor.
let package = Package(
    name: "BitKit",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [
        .library(name: "BitKit", targets: ["BitKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0"),
    ],
    targets: [
        .target(name: "BitKit", dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
                resources: [.copy("Resources/Print")]),
        // GRDB: KoreanTests reads the page_search index directly.
        .testTarget(name: "BitKitTests", dependencies: ["BitKit", .product(name: "GRDB", package: "GRDB.swift")]),
    ],
    swiftLanguageModes: [.v6]
)
