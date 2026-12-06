#!/bin/bash
# All checks: lints, BitKit and BitTextKit tests, Server tests, Mac and iPhone builds.
# Usage: tools/check.sh [--no-build] [--no-server]
set -uo pipefail
case "${1:-}" in -h|--help) sed -n '2,3p' "$0" | cut -c3-; exit 0;; esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
. tools/lib.sh
BUILD=1; SERVER=1
for a in "$@"; do case $a in --no-build) BUILD=0;; --no-server) SERVER=0;; esac; done
fail=0
step() { printf '\n== %s\n' "$1"; }

step lints
tools/lint.sh || fail=1

step "BitKit tests"
wait_for_build_slot
LOG=$(mktemp -t bit-swift-test)
if (cd Packages/BitKit && swift test > "$LOG" 2>&1); then tail -1 "$LOG"
else quiet < "$LOG" | rg 'error:|failed|Expectation failed' | head -30; echo "FAILED (log: $LOG)"; fail=1; fi

step "BitTextKit tests"
wait_for_build_slot
LOG=$(mktemp -t bit-swift-test)
if (cd Packages/BitTextKit && swift test > "$LOG" 2>&1); then rg 'Test run with' "$LOG" | tail -1
else quiet < "$LOG" | rg 'error:|failed|Expectation failed' | head -30; echo "FAILED (log: $LOG)"; fail=1; fi

if [ $SERVER = 1 ]; then
  step "Server tests"
  tools/server-test.sh || fail=1
fi

if [ $BUILD = 1 ]; then
  for scheme in BitMac BitiOS; do
    step "build $scheme"
    wait_for_build_slot
    xcbuild "$scheme" 2>&1 | quiet | rg 'error:' | head -20
    [ "${PIPESTATUS[0]}" = 0 ] && echo ok || fail=1
  done
fi

[ $fail = 0 ] && echo $'\nall checks passed' || echo $'\nCHECKS FAILED'
exit $fail
