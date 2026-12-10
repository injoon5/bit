#!/bin/bash
# Run only the checks for files changed since main (committed or not): the matching
# `swift test --filter`, the Server tests, or the app build. Use it after a fix, then hand back.
# Usage: tools/test-changed.sh [base-ref]   (default: main)   -n: print the commands only
case "${1:-}" in -h|--help) sed -n '2,4p' "$0" | cut -c3-; exit 0;; esac
DRY=0; [ "${1:-}" = -n ] && { DRY=1; shift; }
ROOT=$(cd "$(dirname "$0")/.." && pwd); cd "$ROOT" || exit 1
. tools/lib.sh
BASE=$(git merge-base "${1:-main}" HEAD)
files=$( { git diff --name-only "$BASE"; git ls-files --others --exclude-standard; } | sort -u)
[ -z "$files" ] && { echo "nothing changed since ${1:-main}"; exit 0; }

filters=(); full=0; server=0; mac=0; ios=0; lint=0; textkit=0; fuzz=0; notices=0
add() { filters+=("$@"); }
while read -r f; do
  # Anything that feeds Apps/Shared/ThirdPartyNotices.txt: it must be regenerated and committed with it.
  case $f in
    Packages/TypstKit/rust/Cargo.lock|Packages/*/Package.resolved|project.yml|tools/notices.sh|tools/licenses/*|\
    Packages/BitTextKit/Sources/BitTextKit/Resources/Fonts/*|Apps/Shared/Fonts/*|Apps/Shared/ThirdPartyNotices.txt) notices=1;;
  esac
  case $f in
    # PeerFuzz runs alone (CLAUDE.md), after everything else, and only when its own file changed.
    Packages/BitKit/Tests/BitKitTests/PeerFuzzTests.swift) fuzz=1;;
    Packages/BitKit/Tests/BitKitTests/*.swift) add "$(basename "$f" .swift)";;
    Packages/BitKit/Tests/*) full=1;;
    Packages/BitKit/Sources/BitKit/Markdown/*) add ParserTests KoreanTests RenderGoldenTests EditCommandTests TypingRulesTests SelectionRulesTests StructureCommandsTests;;
    Packages/BitKit/Sources/BitKit/Render/*|Packages/BitKit/Sources/BitKit/Export/*|Packages/BitKit/Sources/BitKit/Resources/*) add RendererTests RenderGoldenTests;;
    Packages/BitKit/Sources/BitKit/Agent/*) add AgentTests;;
    Packages/BitKit/Sources/BitKit/Peer/*) add PeerTests PeerTransportTests;;
    Packages/BitKit/Sources/BitKit/Sync/*|Packages/BitKit/Sources/BitKit/Merge/*) add SyncTests EngineTests PeerTests;;
    Packages/BitKit/Sources/BitKit/Fixture/*|Packages/BitKit/Sources/BitKit/Samples/*) add FixtureTests RenderGoldenTests;;
    Packages/BitKit/Sources/BitKit/Store/*) add StoreTests CollectionTests ObservationTests SyncTests;;
    Packages/BitKit/*) full=1;;
    Server/src/*|Server/test/*|Server/wrangler*.jsonc) server=1;;
    Packages/BitTextKit/*) textkit=1; mac=1; ios=1;;
    Packages/TypstKit/*|Apps/Shared/*|project.yml|Config/*) mac=1; ios=1;;
    Apps/Mac/*) mac=1;;
    Apps/iOS/*) ios=1;;
  esac
  lint=1
done <<< "$files"

run() { echo "+ $*"; [ $DRY = 1 ] || "$@"; }
fail=0
[ $lint = 1 ] && { run tools/lint.sh || fail=1; }
[ $notices = 1 ] && { run tools/notices.sh --check || fail=1; }
if [ $full = 1 ] || [ ${#filters[@]} -gt 0 ]; then
  wait_for_build_slot
  if [ $full = 1 ]; then cmd=(swift test --skip PeerFuzzTests); else
    pat=$(printf '%s\n' "${filters[@]}" | sort -u | paste -sd'|' -); cmd=(swift test --filter "$pat"); fi
  echo "+ (cd Packages/BitKit && ${cmd[*]})"
  [ $DRY = 1 ] || { (cd Packages/BitKit && "${cmd[@]}" 2>&1) | quiet | rg 'error:|failed|passed after' | tail -15; [ "${PIPESTATUS[0]}" = 0 ] || fail=1; }
fi
if [ $textkit = 1 ]; then
  wait_for_build_slot
  echo "+ (cd Packages/BitTextKit && swift test)"
  [ $DRY = 1 ] || { (cd Packages/BitTextKit && swift test 2>&1) | quiet | rg 'error:|failed|Test run with' | tail -15; [ "${PIPESTATUS[0]}" = 0 ] || fail=1; }
fi
[ $server = 1 ] && { run tools/server-test.sh || fail=1; }
for s in $([ $mac = 1 ] && echo BitMac) $([ $ios = 1 ] && echo BitiOS); do
  wait_for_build_slot
  echo "+ build $s"
  [ $DRY = 1 ] || { xcbuild "$s" 2>&1 | quiet | rg 'error:' | head -20; [ "${PIPESTATUS[0]}" = 0 ] || fail=1; }
done
if [ $fuzz = 1 ]; then
  # Alone: no other build or test of this script runs, and none elsewhere on the machine.
  while pgrep -f 'xcodebuild|swift-build|swift-test|swiftpm-testing-helper' >/dev/null; do echo "waiting to run PeerFuzzTests alone"; sleep 20; done
  echo "+ (cd Packages/BitKit && swift test --filter PeerFuzzTests)"
  [ $DRY = 1 ] || { (cd Packages/BitKit && swift test --filter PeerFuzzTests 2>&1) | quiet | rg 'error:|failed|Test run with' | tail -15; [ "${PIPESTATUS[0]}" = 0 ] || fail=1; }
fi
exit $fail
