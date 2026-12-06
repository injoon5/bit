// swift-tools-version:5.10
// The hot reload dylib for the iPhone Simulator: InjectionLite plus a small shim,
// built by tools/hotreload/run.sh and injected at launch with
// SIMCTL_CHILD_DYLD_INSERT_LIBRARIES. Never linked into the app.
import PackageDescription

let package = Package(
    name: "BitHotReload",
    platforms: [.iOS("17.0")],
    products: [
        .library(name: "BitHotReload", type: .dynamic, targets: ["HotReloadShim", "HotReloadBoot"]),
    ],
    dependencies: [
        // Pinned: bump on purpose, then rebuild with run.sh.
        .package(url: "https://github.com/johnno1962/InjectionLite.git", exact: "3.0.4"),
    ],
    targets: [
        .target(name: "HotReloadShim", dependencies: [.product(name: "InjectionLite", package: "InjectionLite")]),
        // A load-time constructor that starts the shim (Swift has none of its own).
        .target(name: "HotReloadBoot", dependencies: ["HotReloadShim"]),
    ],
    swiftLanguageVersions: [.v5]
)
