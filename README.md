<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Branding/out/readme/banner-dark.png">
  <img src="Branding/out/readme/banner-light.png" alt="bit" width="640">
</picture>

# bit

Markdown notes for Mac and iPhone. Every page is a Markdown file with its title on the first line, and bit shows it as
you write: tables, math, to-dos, images and collections of pages, in native AppKit and UIKit apps. Sync works
without an account. Your Mac and iPhone sync directly when they're near each other, or through a server you run
yourself on Cloudflare's free plan or in Docker.

Download bit and read how it works at [bit.injoon5.com](https://bit.injoon5.com).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Site/web/src/assets/shots/mac-writing-dark.png">
  <img src="Site/web/src/assets/shots/mac-writing-light.png" alt="The page “Writing in bit” on Mac." width="100%">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Site/web/src/assets/shots/mac-tables-dark.png">
  <img src="Site/web/src/assets/shots/mac-tables-light.png" alt="A page with a table and math in bit on Mac." width="100%">
</picture>

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Site/web/src/assets/shots/iphone-today-dark.png">
  <img src="Site/web/src/assets/shots/iphone-today-light.png" alt="Today in bit on iPhone." width="32%">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Site/web/src/assets/shots/iphone-reading-dark.png">
  <img src="Site/web/src/assets/shots/iphone-reading-light.png" alt="The Reading log collection on iPhone." width="32%">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Site/web/src/assets/shots/iphone-library-dark.png">
  <img src="Site/web/src/assets/shots/iphone-library-light.png" alt="The page list on iPhone." width="32%">
</picture>
</p>

## Install

- **Mac:** download `bit.dmg` from the [latest release](https://github.com/injoon5/bit/releases/latest). bit isn't
  notarized, so macOS asks you to allow it the first time you open it. Updates come through the app (Sparkle).
- **iPhone:** add `https://bit.injoon5.com/sidestore.json` as a source in SideStore, or build it with Xcode (below).
- **Sync server:** the Deploy to Cloudflare button or the Docker image, in [Server/README.md](Server/README.md).

## Build

Needs Xcode 27 (iOS and macOS 27), [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Rust toolchain for Typst.

```sh
tools/bootstrap.sh   # builds BitTypstFFI.xcframework (Typst), generates bit.xcodeproj; neither is committed
open bit.xcodeproj
```

Device builds need your team and a bundle ID prefix of your own in `Config/Local.xcconfig` (not committed; see
`Config/Signing.xcconfig`). The apps are then `<prefix>.bit`. Without a team, the Mac app is ad-hoc signed and the
iPhone app builds for the Simulator only.

```
DEVELOPMENT_TEAM = ABCDE12345
BUNDLE_ID_PREFIX = com.example
```

Debug builds show a blue **d** icon (`Apps/Shared/AppIcon-Debug.icon`), so a development build is never mistaken for a
release.

## Code

- `Apps/Mac`, `Apps/iOS`, `Apps/Shared`: the apps.
- `Packages/BitKit`: the store, Markdown, renderers and sync.
- `Packages/BitTextKit`: the TextKit 2 editor.
- `Packages/TypstKit`: printing and PDFs through Typst.
- `Server/`: the sync server, a Cloudflare Worker.
- `Site/`: the website. `Branding/`: marks, icons and OG images ([Branding/README.md](Branding/README.md)).
- `tools/`: checks, releases and screenshot helpers ([tools/README.md](tools/README.md)).

A new Markdown block: its kind in `Packages/BitKit/Sources/BitKit/Markdown/MarkdownTypes.swift`, parsing in
`LineParser.swift`, HTML and Typst in `Render/HTMLRenderer.swift` and `Render/TypstRenderer.swift`, and editor styling
in BitTextKit's `MarkdownStyler.swift`.

## Checks

```sh
tools/check.sh          # lint, BitKit tests, server tests, Mac and iPhone builds
tools/test-changed.sh   # only the checks for files changed since main
```

`check.sh` leaves the apps in `build/DerivedData`. To try the Mac app on test data, never on your own notes:

```sh
build/DerivedData/Build/Products/Debug/bit.app/Contents/MacOS/bit -BitDatabase /tmp/x.sqlite -BitFixture YES &
```

The iPhone app in the Simulator: `tools/hotreload/run.sh -BitDatabase x.sqlite -BitFixture YES`.

Releases (the Mac .dmg with Sparkle updates, the unsigned .ipa and the SideStore source) come from `tools/release.sh`;
see [tools/README.md](tools/README.md).

## License

AGPL-3.0 ([LICENSE](LICENSE)). A one-person project with no warranty. Report problems in
[GitHub Issues](https://github.com/injoon5/bit/issues).
