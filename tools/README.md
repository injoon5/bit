# tools

Each tool prints its details with `--help` (Swift scripts: `swift tools/<name>.swift --help`).

| Tool | Use |
|---|---|
| `bootstrap.sh [--force]` | First build from a clone: Typst (BitTypstFFI.xcframework) and bit.xcodeproj |
| `release.sh <version> [--out DIR]` | A release: Mac .dmg (Apple Development-signed, Sparkle EdDSA-signed), unsigned .ipa, appcast.xml, sidestore.json; prints the `gh release create --draft` command |
| `notices.sh [--check]` | Regenerates `Apps/Shared/ThirdPartyNotices.txt` (Acknowledgements in both apps) from Cargo.lock, the Package.resolved pins, Sparkle's version and the bundled fonts; `--check` only compares |
| `stats.sh` | Download counts per release (bit.dmg, bit.ipa) and appcast.xml fetches, about one per Mac per day; no telemetry |
| `check.sh [--no-build] [--no-server]` | All checks: lints, BitKit and BitTextKit tests, Server tests, Mac and iPhone builds |
| `test-changed.sh [-n] [base]` | Only the checks for files changed since main; `notices.sh --check` when Cargo.lock, a Package.resolved, project.yml or a font changed |
| `lint.sh` | The repo lints (milestone names, deleted docs, old flags, banned frameworks) |
| `server-test.sh [test/x.mjs]` | Worker typecheck plus `Server/test/*.mjs` against a throwaway `wrangler dev` |
| `regen-goldens.sh` | Regenerates the render goldens after an intended renderer change |
| `macshot.sh <show> <out.png> [light\|dark]` | Screenshot of one `-BitShow` state of the Release Mac app on a scratch store |
| `shot.sh <pid> <out.png> [title] [pad]` | Screenshot of one bit process's windows only |
| `bench-typing.sh [runs]` | Mac typing benchmark, Latin / Korean / structural p50s |
| `realinput.swift ime\|clicks <pid>` | Real Korean typing and clicks (HID events) |
| `jumps.swift <pid>` | ⌘↓ / ⌘↑ with real keys; the caret must stay visible |
| `axdump.swift <pid>` | The AX tree |
| `axedit.swift <pid> <find> <replace>` | An undoable edit through Accessibility |
| `swipe.swift <pid> <x> <y> <dx> <dy> [steps]` | A trackpad swipe at a point |
| `weight-measure.swift [sheet.png]` | Korean vs Latin weight for each font cut |
| `hotreload/run.sh`, `hotreload/wait.py` | iPhone Simulator hot reload (see CLAUDE.md) |
| `vault-reset reset\|examples\|tree --store <path>` | Trims a vault and adds the Examples pages (`swift run --package-path tools/vault-reset vault-reset` prints usage) |
| `hooks/prefer-rg.sh` | Claude Code hook: ripgrep instead of grep/find |

## Launch flags

Every flag is in `Apps/Shared/LaunchOptions.swift`, one doc comment each; `-BitShow` names are in each app's `LaunchHooks.show`.
Always on a scratch store: `-BitDatabase /tmp/x.sqlite`.

| Flag | Use |
|---|---|
| `-BitFixture YES` | Seeds the test data; titles in `Fixture.Titles` |
| `-BitFixtureRows N` | Rows in the big collection (benches) |
| `-BitFixtureDays N` | Journal days |
| `-BitFixturePages N` | Vault pages (search benches) |
| `-BitFixtureExtra N` | Extra plain pages |
| `-BitDemo YES` | The feature tour, for people, not tests |

## Testing notes

- `bit` command: `bit.app/Contents/Helpers/bit --database <scratch.sqlite> …`; always pass `--database`, never the default store.
- Agent API: `tools/server-test.sh test/agent-api.mjs`; the two-engine test is `BIT_WRANGLER=http://127.0.0.1:<port> swift test --filter AgentRemoteTests`.
- Nearby: scratch stores use `_bit-peer-test._tcp`; two scratch instances with `-BitServer http://127.0.0.1:<port> -BitDevSignIn YES -BitSyncLog YES` find each other.
- Convergence fuzz: `swift test --filter PeerFuzzTests`; `BIT_FUZZ_SEEDS=1-40` for the full sweep. Run it alone.

## Third-party notices

`Apps/Shared/ThirdPartyNotices.txt` is generated: never edit it by hand. After changing `Packages/TypstKit/rust/Cargo.lock`,
a `Package.resolved`, Sparkle's version in project.yml or a bundled font, run `tools/notices.sh` and commit the file with
the change; `test-changed.sh` fails until you do. It lists each component (name, version, SPDX license) and then each
distinct license text once. Rust counts only crates linked into the apps: normal dependencies for the Apple targets, no
build-, dev- or proc-macro crates. A crate that ships no license file gets the standard text from `tools/licenses/`.
Swift packages' license files are fetched once per pinned revision into `build/notices/`. The apps show the file as
Acknowledgements: bit ▸ Acknowledgements on the Mac, the last row of Settings on the iPhone.

## Releases

`tools/release.sh 1.2.3` first runs `tools/notices.sh` and stops if `Apps/Shared/ThirdPartyNotices.txt` changed or isn't
committed. Then it builds both apps in Release (`build/release/DerivedData`), versioned 1.2.3, build 10203
(Sparkle compares the build). Outputs go to `build/release/1.2.3/`; `sidestore.json` also goes to
`Site/web/public/`, served at bit.injoon5.com/sidestore.json once the site deploys. Publish in this order: the GitHub
release (the printed command makes a draft; publishing it makes it latest), then the site.

- **Mac signing**: the Apple Development certificate of the team in `Config/Local.xcconfig`, never ad hoc, so every
  update keeps the same designated requirement and macOS and the Keychain see the same app. Not notarized (that needs
  the paid program), so people click Open Anyway once; Sparkle updates after that need nothing.
- **Sparkle**: `SUFeedURL` is `github.com/injoon5/bit/releases/latest/download/appcast.xml`, so each release attaches
  its own `appcast.xml`. Each .dmg is signed with the EdDSA key in the login Keychain (account `dev.ij5.bit`, made
  with Sparkle's `generate_keys --account dev.ij5.bit`); its public half is `SUPublicEDKey` in project.yml. Losing the
  key means no more updates for existing installs: back it up with `generate_keys --account dev.ij5.bit -x <file>`
  to somewhere safe, never the repo. Debug builds and scratch launches (`-BitDatabase`) never check.
- **iPhone**: `bit.ipa` is unsigned; SideStore, AltStore and other tools sign it with the person's Apple Account.
