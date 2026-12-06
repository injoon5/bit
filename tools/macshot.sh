#!/bin/zsh
# macshot.sh <show> <out.png> [appearance light|dark] [extra launch args…]
# Launches the Release Mac app on a fresh seeded scratch store, in the
# background (no focus), opens `-BitShow <show>` (settings, icon, completion,
# trash), takes a real screenshot of that process's windows only (shot.swift)
# and quits it. Never touches your notes or another running bit.
# Open Quickly is clipped glass, which ScreenCaptureKit doesn't capture: use
# `-BitShow quickopen -BitSnapshot <png> -BitQuitAfterSnapshot YES` for it.
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0;; esac
SHOW=$1; OUT=$2; APPEARANCE=${3:-light}; shift 3 2>/dev/null
ROOT=${0:a:h:h}
APP=${BIT_APP:-$ROOT/build/dd/Build/Products/Release/bit.app}
DB=$(mktemp -d)/shot.sqlite
TITLE=-; [ "$SHOW" = trash ] && TITLE=Trash
"$APP/Contents/MacOS/bit" -BitDatabase "$DB" -BitFixture YES -BitBackground YES -ApplePersistenceIgnoreState YES \
  -BitPage "${BIT_PAGE:-On writing}" -BitAppearance $APPEARANCE -BitShow $SHOW "$@" >/dev/null 2>&1 &
PID=$!
sleep ${BIT_WAIT:-3.5}
"${0:a:h}/shot.sh" $PID "$OUT" "$TITLE" ${BIT_PAD:-0}
kill $PID
rm -rf "${DB:h}"
