#!/bin/zsh
# run.sh [app launch args…] — build bit for the iPhone Simulator with hot reload
# and launch it (e.g. run.sh -BitDatabase hr.sqlite -BitFixture YES). Then, after
# each save: tools/hotreload/wait.py <file.swift>.
#
# - Simulator: $BIT_SIM_DEVICE (default "iPhone 17"), slimmed with simslim
#   (photos stays on for the photo picker). Never creates a second simulator.
# - The app: Debug, in its own build/hotreload/DerivedData, with
#   -interposable, frontend command lines in the build log and no compilation
#   cache. Normal Debug/Release builds are untouched.
# - InjectionLite + shim: one dylib (tools/hotreload), injected with
#   SIMCTL_CHILD_DYLD_INSERT_LIBRARIES; it watches this worktree only.
# - Logs: build/hotreload/events.jsonl (one JSON line per event) and
#   build/hotreload/app.log (the app's stdout).
set -euo pipefail
ROOT=$(git -C ${0:a:h} rev-parse --show-toplevel)
HR=$ROOT/build/hotreload
SIMSLIM=${SIMSLIM:-$HOME/go/bin/simslim}
DEVICE=${BIT_SIM_DEVICE:-iPhone 17}
BUNDLE=dev.ij5.bit
mkdir -p $HR/results
say() { print -r -- "hotreload: $*" }
fail() { print -r -- "hotreload: $*" >&2; exit 1 }

# 1. The simulator, slim.
UDID=$(xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json, sys
name = sys.argv[1]
devs = [d for r in json.load(sys.stdin)["devices"].values() for d in r if d["name"] == name]
devs.sort(key=lambda d: d["state"] != "Booted")
print(devs[0]["udid"] if devs else "")' "$DEVICE")
[[ -n $UDID ]] || fail "no simulator named \"$DEVICE\""
[[ -x $SIMSLIM ]] || fail "simslim not found at $SIMSLIM"
if ! xcrun simctl list devices | grep -q "$UDID) (Booted)"; then
    say "booting $DEVICE slim (simslim)…"
    $SIMSLIM on $UDID --except photos >/dev/null
elif ! $SIMSLIM list | grep "$UDID" | grep -q slim; then
    say "slimming $DEVICE (simslim)…"
    $SIMSLIM on $UDID --except photos --no-reboot >/dev/null
fi

# 2. The project and the Typst framework a fresh worktree lacks.
if [[ ! -d $ROOT/bit.xcodeproj || $ROOT/project.yml -nt $ROOT/bit.xcodeproj ]]; then
    (cd $ROOT && xcodegen generate --quiet)
fi
FFI=Packages/TypstKit/BitTypstFFI.xcframework
if [[ ! -d $ROOT/$FFI ]]; then
    MAIN=$(git -C $ROOT worktree list --porcelain | awk 'NR==1 {print $2}')
    if [[ -d $MAIN/$FFI ]]; then cp -Rc $MAIN/$FFI $ROOT/$FFI
    else say "building $FFI…"; (cd $ROOT/Packages/TypstKit && ./build-xcframework.sh); fi
fi

# 3. The injected dylib (rebuilt when its sources change).
SHIM=$HR/ShimData/Build/Products/Debug-iphonesimulator/PackageFrameworks/BitHotReload.framework/BitHotReload
if [[ ! -f $SHIM || -n $(find $ROOT/tools/hotreload/Package.swift $ROOT/tools/hotreload/Sources -newer $SHIM -type f) ]]; then
    say "building the hot reload dylib…"
    (cd $ROOT/tools/hotreload && xcodebuild -quiet -scheme BitHotReload -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath $HR/ShimData build) \
        > $HR/shim-build.log 2>&1 || { grep -E 'error:' $HR/shim-build.log | head -20; fail "dylib build failed ($HR/shim-build.log)"; }
fi

# 4. The app, built for hot reload.
RESULT=$HR/results/$(date +%Y%m%d-%H%M%S).xcresult
say "building bit…"
if ! xcodebuild -quiet -project $ROOT/bit.xcodeproj -scheme BitiOS -configuration Debug \
    -destination "id=$UDID" -derivedDataPath $HR/DerivedData -resultBundlePath $RESULT \
    OTHER_LDFLAGS='$(inherited) -Xlinker -interposable' \
    EMIT_FRONTEND_COMMAND_LINES=YES COMPILATION_CACHE_ENABLE_CACHING=NO \
    build > $HR/build.log 2>&1; then
    grep -E ': error:' $HR/build.log | sort -u | head -30
    fail "build failed ($HR/build.log, $RESULT)"
fi
ls -dt $HR/results/*.xcresult | tail -n +4 | xargs rm -rf
BUILD_LOG=$(ls -t $HR/DerivedData/Logs/Build/*.xcactivitylog 2>/dev/null | head -1)
[[ -n $BUILD_LOG ]] || fail "no build log in $HR/DerivedData/Logs/Build"

# 5. Install and launch with the dylib injected.
xcrun simctl install $UDID $HR/DerivedData/Build/Products/Debug-iphonesimulator/bit.app
xcrun simctl terminate $UDID $BUNDLE >/dev/null 2>&1 || true
: > $HR/events.jsonl
: > $HR/app.log
SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$SHIM \
SIMCTL_CHILD_INJECTION_DIRECTORIES=$ROOT \
SIMCTL_CHILD_NO_BUILTIN=1 \
SIMCTL_CHILD_BIT_HOTRELOAD=1 \
SIMCTL_CHILD_BIT_HOTRELOAD_LOG=$HR/events.jsonl \
SIMCTL_CHILD_BIT_HOTRELOAD_STDOUT=$HR/app.log \
    xcrun simctl launch $UDID $BUNDLE -HotReloadingBuildLogsDir $BUILD_LOG "$@" >/dev/null

# 6. Warm up: InjectionLite drops the first file event after it starts
#    watching, so spend it on a throwaway file, never a real edit.
for _ in {1..300}; do grep -q '"event":"watching"' $HR/events.jsonl && break; sleep 0.1; done
grep -q '"event":"watching"' $HR/events.jsonl || fail "the app never started watching (see $HR/app.log)"
WATCHED=$(grep -m1 '"event":"watching"' $HR/events.jsonl | /usr/bin/python3 -c 'import json,sys; print(json.loads(sys.stdin.read())["dirs"])')
[[ $WATCHED == "$ROOT/..." ]] || say "warning: watching $WATCHED, not just this worktree"
date +%s.%N > $HR/warmup.txt
sleep 0.5
print -r -- "{\"event\":\"ready\",\"t\":$(date +%s.%N)}" >> $HR/events.jsonl
say "ready on $DEVICE: after saving a file, run tools/hotreload/wait.py <file.swift>"
