// swift-tools-version: 6.2
import PackageDescription

// TypstKit: Swift wrapper around the Typst compiler (Rust, C ABI).
// Build the binary first: ./build-xcframework.sh
let package = Package(
    name: "TypstKit",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [.library(name: "TypstKit", targets: ["TypstKit"])],
    targets: [
        .binaryTarget(name: "BitTypstFFI", path: "BitTypstFFI.xcframework"),
        .target(name: "TypstKit", dependencies: ["BitTypstFFI"]),
    ],
    swiftLanguageModes: [.v6]
)
