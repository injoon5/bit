#!/bin/sh
# Regenerates BitKit's render goldens (Packages/BitKit/Tests/Goldens) from the current renderers.
set -eu
if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  echo "usage: tools/regen-goldens.sh  -- rewrites every file in Packages/BitKit/Tests/Goldens (BIT_RECORD_GOLDENS=1); review the diff, never hand-edit goldens"
  exit 0
fi
cd "$(dirname "$0")/../Packages/BitKit"
BIT_RECORD_GOLDENS=1 swift test --filter RenderGoldenTests 2>&1 | tail -3
git status --short -- Tests/Goldens
