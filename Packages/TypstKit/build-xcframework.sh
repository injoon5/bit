#!/bin/zsh
# Builds rust/ (the Typst C ABI) into BitTypstFFI.xcframework for
# macOS arm64, iOS arm64 and iOS Simulator arm64. Run once before building the
# apps, and again after changing rust/. The output is not committed.
set -euo pipefail
cd "${0:A:h}"

export MACOSX_DEPLOYMENT_TARGET=27.0
export IPHONEOS_DEPLOYMENT_TARGET=27.0
TARGETS=(aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim)

rustup target add "${TARGETS[@]}" >/dev/null
for t in "${TARGETS[@]}"; do
  echo "› cargo build --release --target $t"
  cargo build --manifest-path rust/Cargo.toml --release --target "$t"
done

rm -rf BitTypstFFI.xcframework
args=()
for t in "${TARGETS[@]}"; do
  args+=(-library "rust/target/$t/release/libbit_typst.a" -headers rust/include)
done
xcodebuild -create-xcframework "${args[@]}" -output BitTypstFFI.xcframework >/dev/null
du -sh BitTypstFFI.xcframework/*/libbit_typst.a
echo "✓ BitTypstFFI.xcframework"
