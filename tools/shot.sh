#!/bin/zsh
# shot.sh <pid> <out.png> [window-title|-] [pad] — see shot.swift (compiled to build/shot on first use).
# Captures only the windows of process <pid> (the bit you launched), never another bit.
# Launch the app binary yourself (…/bit.app/Contents/MacOS/bit -BitDatabase … -BitBackground YES &) and pass $!:
# never `pkill -x bit` (the Simulator's host process and your own bit share the name).
# If Screen Time shields the window, use -BitSnapshot <png> -BitQuitAfterSnapshot YES instead.
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0;; esac
ROOT=${0:a:h:h}
[ -x $ROOT/build/shot ] && [ $ROOT/build/shot -nt $ROOT/tools/shot.swift ] || swiftc -O $ROOT/tools/shot.swift -o $ROOT/build/shot
$ROOT/build/shot "$1" "$2" "${3:--}" "${4:-0}"
