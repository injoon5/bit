#!/bin/zsh
# bench-typing.sh [runs]: the Mac typing benchmark (90% into 20k words) on a
# scratch store, N runs; prints Latin / Korean / structural p50s per run.
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0;; esac
ROOT=${0:a:h:h}
APP=$ROOT/build/dd/Build/Products/Release/bit.app/Contents/MacOS/bit
for i in $(seq ${1:-3}); do
  DB=$(mktemp -d)/b.sqlite
  $APP -BitDatabase $DB -BitFixture YES -ApplePersistenceIgnoreState YES -BitBackground YES -BitBench typing -BitQuitAfterBench YES 2>&1 \
    | sed -n '/BITBENCH-BEGIN/,/BITBENCH-END/p' | python3 -c '
import sys, json
t = json.loads("".join(l for l in sys.stdin if not l.startswith("BITBENCH")))["typingAt90pct"]
print("latin", t["latinKeystrokeMs"], "korean", t["koreanCompositionStepMs"], "structural", t["structuralEditMs"])'
done
