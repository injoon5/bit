# Shared helpers for tools/*.sh (sourced, not run).
ROOT=${ROOT:-$(git rev-parse --show-toplevel)}
DERIVED="$ROOT/build/DerivedData"   # one fixed folder, so repeat builds and scratch launches are incremental

# Drop the harmless wrapper line `error: the following command failed with exit code N`.
quiet() { rg -v --line-buffered '^error: the following command failed with exit code [0-9]+( but produced no further output)?$' || true; }

# At most two heavy builds on the machine at once (two at once already ran the Mac out of memory).
wait_for_build_slot() {
  while [ "$(pgrep -f 'xcodebuild|swift-build|swift-test|swiftpm-testing-helper' | wc -l)" -ge 2 ]; do
    echo "waiting for a build slot (2 heavy builds running)"; sleep 20
  done
}

# xcbuild SCHEME: build an app into $DERIVED.
xcbuild() {
  local dest='platform=macOS'
  [ "$1" = BitiOS ] && dest='platform=iOS Simulator,name=iPhone 17'
  # Regenerated every time (well under a second): a merge or a new file otherwise builds a stale project.
  (cd "$ROOT" && xcodegen -q)
  xcodebuild -quiet -project "$ROOT/bit.xcodeproj" -scheme "$1" -destination "$dest" -derivedDataPath "$DERIVED" build
}
