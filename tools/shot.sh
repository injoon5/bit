#!/bin/zsh
# shot.sh <out.png> [window-title|-] [pad] — see shot.swift (compiled to build/shot on first use).
ROOT=${0:a:h:h}
[ -x $ROOT/build/shot ] || swiftc -O $ROOT/tools/shot.swift -o $ROOT/build/shot
$ROOT/build/shot "$1" "${2:--}" "${3:-0}"
