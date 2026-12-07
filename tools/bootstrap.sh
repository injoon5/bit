#!/bin/bash
# First build from a fresh clone: builds Typst (BitTypstFFI.xcframework, needs a Rust toolchain)
# and generates bit.xcodeproj (needs XcodeGen). Then `open bit.xcodeproj`.
# Usage: tools/bootstrap.sh [--force]   (--force rebuilds Typst even if it's already built)
set -euo pipefail
case "${1:-}" in -h|--help) sed -n '2,4p' "$0" | cut -c3-; exit 0;; esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

missing=()
command -v xcodebuild >/dev/null || missing+=("Xcode 27 (xcodebuild)")
command -v xcodegen >/dev/null || missing+=("XcodeGen: brew install xcodegen")
command -v cargo >/dev/null && command -v rustup >/dev/null || missing+=("Rust: https://rustup.rs")
if [ ${#missing[@]} -gt 0 ]; then
  printf 'Missing:\n'; printf '  %s\n' "${missing[@]}"; exit 1
fi

if [ "${1:-}" = --force ] || [ ! -d Packages/TypstKit/BitTypstFFI.xcframework ]; then
  echo "› Typst (a few minutes the first time)"
  Packages/TypstKit/build-xcframework.sh
else
  echo "✓ BitTypstFFI.xcframework already built (--force rebuilds it)"
fi

echo "› xcodegen"
xcodegen -q
echo "✓ bit.xcodeproj"

if [ ! -f Config/Local.xcconfig ]; then
  echo
  echo "To run on a device, create Config/Local.xcconfig with your team and bundle ID prefix:"
  echo "  DEVELOPMENT_TEAM = ABCDE12345"
  echo "  BUNDLE_ID_PREFIX = com.example"
fi
