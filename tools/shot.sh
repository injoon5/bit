#!/bin/zsh
# shot.sh <pid> <out.png> [window-title|-] [pad] — see shot.swift (compiled to build/shot on first use).
# Captures only the windows of process <pid> (the bit you launched), never another bit.
ROOT=${0:a:h:h}
[ -x $ROOT/build/shot ] && [ $ROOT/build/shot -nt $ROOT/tools/shot.swift ] || swiftc -O $ROOT/tools/shot.swift -o $ROOT/build/shot
$ROOT/build/shot "$1" "$2" "${3:--}" "${4:-0}"
