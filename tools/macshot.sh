#!/bin/zsh
# macshot.sh <show> <out.png> [appearance light|dark] [extra launch args…]
# Launches the Release Mac app on a fresh seeded scratch store, opens
# `-BitShow <show>` (settings, icon, quickopen, completion, trash), takes a
# real screenshot of bit's windows only (shot.swift) and quits. Never touches
# your notes.
# Open Quickly is clipped glass, which ScreenCaptureKit doesn't capture, so it
# is grabbed from the screen instead, and only while bit is frontmost.
SHOW=$1; OUT=$2; APPEARANCE=${3:-light}; shift 3 2>/dev/null
ROOT=${0:a:h:h}
APP=${BIT_APP:-$ROOT/build/dd/Build/Products/Release/bit.app}
DB=$(mktemp -d)/shot.sqlite
TITLE=-; [ "$SHOW" = trash ] && TITLE=Trash
pkill -x bit; sleep 0.5
open -n "$APP" --args -BitDatabase "$DB" -BitSeed YES -ApplePersistenceIgnoreState YES \
  -BitPage "${BIT_PAGE:-On writing}" -BitAppearance $APPEARANCE -BitShow $SHOW "$@"
sleep ${BIT_WAIT:-3.5}
if [ "$SHOW" = quickopen ]; then
  FRONT=$(osascript -e 'tell application "System Events" to get name of first process whose frontmost is true')
  if [ "$FRONT" != bit ]; then echo "bit is not frontmost; not capturing the screen"; pkill -x bit; exit 1; fi
  R=$(swift -e '
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in list where (w["kCGWindowOwnerName"] as? String) == "bit" && (w["kCGWindowLayer"] as? Int) == 0 {
  let b = w["kCGWindowBounds"] as! [String: Any]
  if (b["Height"] as! Double) > 300 { print("\(Int(b["X"] as! Double)),\(Int(b["Y"] as! Double)),\(Int(b["Width"] as! Double)),\(Int(b["Height"] as! Double))"); break }
}' 2>/dev/null)
  screencapture -x -R $R "$OUT" && echo "$OUT"
else
  "${0:a:h}/shot.sh" "$OUT" "$TITLE" ${BIT_PAD:-0}
fi
pkill -x bit
