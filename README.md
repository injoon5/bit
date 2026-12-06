# bit

A personal notes app for one person: a native Mac app (AppKit) and a native iPhone app (UIKit), with sync through a small
Cloudflare Worker. A page is one markdown string; properties are page fields; sync stays out of sight. It's personal
software, installed from Xcode, never a product.

`Apps/Mac`, `Apps/iOS`, `Apps/Shared`: the apps. `Packages/BitKit`: store, markdown, renderers, sync. `Packages/BitTextKit`:
the TextKit 2 editor. `Packages/TypstKit`: print and PDF through Typst. `Server/`: the Worker. `tools/`: checks, benches and
screenshot helpers ([tools/README.md](tools/README.md)).

## Build

Needs Xcode 27 (iOS and macOS 27), [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Rust toolchain for Typst.

```sh
Packages/TypstKit/build-xcframework.sh   # builds BitTypstFFI.xcframework (not committed)
xcodegen                                 # generates bit.xcodeproj (not committed)
```

Device builds need a team in `Config/Local.xcconfig` (see `Config/Signing.xcconfig`). Without one, the Mac app is
ad-hoc signed and the iPhone app builds for the Simulator only. The Worker's sync endpoint sits behind Cloudflare Access;
point `Server/wrangler.jsonc` at your own before deploying.

## Checks

```sh
tools/check.sh          # lints, BitKit tests, Server tests, Mac and iPhone builds
tools/test-changed.sh   # only the checks for files changed since main
```
