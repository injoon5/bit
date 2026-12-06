# tools

Each tool prints its details with `--help` (Swift scripts: `swift tools/<name>.swift --help`).

| Tool | Use |
|---|---|
| `check.sh [--no-build] [--no-server]` | All checks: lints, BitKit and BitTextKit tests, Server tests, Mac and iPhone builds |
| `test-changed.sh [-n] [base]` | Only the checks for files changed since main |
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
