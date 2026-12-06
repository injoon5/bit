// swift-tools-version: 6.2
import PackageDescription

// BitTextKit: TextKit 2 glue shared by the Mac and iPhone editors.
// It touches AppKit/UIKit, so it uses MainActor default isolation like the apps.
let package = Package(
    name: "BitTextKit",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [.library(name: "BitTextKit", targets: ["BitTextKit"])],
    dependencies: [.package(path: "../BitKit")],
    targets: [
        .target(
            name: "BitTextKit",
            dependencies: [.product(name: "BitKit", package: "BitKit")],
            resources: [.copy("Resources/Fonts")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // Headless editor tests (macOS): a BitTextView on fixture text, no window server needed.
        .testTarget(
            name: "BitTextKitTests",
            dependencies: ["BitTextKit", .product(name: "BitKit", package: "BitKit")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ],
    swiftLanguageModes: [.v6]
)
