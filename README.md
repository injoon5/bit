# bit

A personal notes app for one person: a native Mac app (AppKit) and a native iPhone app (UIKit), with sync through a small
Cloudflare Worker. A page is one markdown string; properties are page fields; sync stays out of sight. It's personal
software, installed from Xcode, never a product.

- **Plan and decisions:** [PLAN.md](PLAN.md) (principles in §0; every decision made along the way in §15 to §15f).
- **Milestones:** each has its branch (`m0-spikes`, `m1` … `m5`) and a results file under [research/](research/)
  (for example [research/m5/results.md](research/m5/results.md)).
- **Layout:** `Apps/Mac`, `Apps/iOS`, `Apps/Shared`; `Packages/BitKit` (store, markdown, renderers, sync),
  `Packages/BitTextKit` (the TextKit 2 editor), `Packages/TypstKit` (print and PDF through Typst); `Server/` (the Worker);
  `tools/` (benchmarks and screenshot helpers, flags in [tools/README.md](tools/README.md)).

## Build

Needs Xcode 27 (iOS and macOS 27), [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Rust toolchain for Typst.

```sh
Packages/TypstKit/build-xcframework.sh   # builds BitTypstFFI.xcframework (not committed)
xcodegen                                 # generates bit.xcodeproj (not committed)
(cd Packages/BitKit && swift test)
xcodebuild -project bit.xcodeproj -scheme BitMac build
xcodebuild -project bit.xcodeproj -scheme BitiOS -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Device builds need a team in `Config/Local.xcconfig` (see `Config/Signing.xcconfig`). Without one, the Mac app is
ad-hoc signed and the iPhone app builds for the Simulator only. The Worker's sync endpoint sits behind Cloudflare Access;
point `Server/wrangler.jsonc` at your own before deploying.
