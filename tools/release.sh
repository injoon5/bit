#!/bin/bash
# Builds a release: bit.dmg (Mac, Sparkle-signed), bit.ipa (iPhone, unsigned), appcast.xml,
# and sidestore.json (also written to Site/web/public/). Prints the `gh release create --draft` command; never runs it.
# Usage: tools/release.sh <version> [--out DIR]   (default DIR: build/release/<version>)
#
# Signing. The Mac app is signed with the Apple Development certificate of the team in Config/Local.xcconfig, the
# same identity Debug builds use (project.yml, macSigning). Ad hoc is not an option: its designated requirement
# changes with every build, so each update would look like a different app to macOS and the Keychain. The script stops
# if the result is ad hoc. An Apple Development certificate lasts a year; a renewed one keeps the same team and
# name, so the designated requirement (bundle ID + team's Apple certificate) still matches.
# Updates carry an EdDSA signature (Sparkle's sign_update) from the private key in the login Keychain, account
# dev.ij5.bit (made once by Sparkle's generate_keys; the public half is SUPublicEDKey in project.yml). The private
# key is never printed or kept: it reaches sign_update through a private temp file, deleted right after.
set -euo pipefail
case "${1:-}" in -h|--help|"") sed -n '2,4p' "$0" | cut -c3-; exit 0;; esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
. tools/lib.sh

VERSION=$1; shift
OUT="$ROOT/build/release/$VERSION"
while [ $# -gt 0 ]; do
  case $1 in --out) OUT=$(mkdir -p "$2" && cd "$2" && pwd); shift 2;; *) echo "unknown option: $1"; exit 1;; esac
done
[[ $VERSION =~ ^([0-9]+)\.([0-9]+)(\.([0-9]+))?$ ]] || { echo "version must be N.N or N.N.N, not $VERSION"; exit 1; }
# CFBundleVersion, which Sparkle compares: 1.2.3 → 10203. Always grows with the version.
BUILD=$(( BASH_REMATCH[1] * 10000 + BASH_REMATCH[2] * 100 + ${BASH_REMATCH[4]:-0} ))
TAG="v$VERSION"
REPO=https://github.com/injoon5/bit
KEY_ACCOUNT=dev.ij5.bit
DERIVED_RELEASE="$ROOT/build/release/DerivedData"
mkdir -p "$OUT"
step() { printf '\n== %s\n' "$1"; }

[ -d Packages/TypstKit/BitTypstFFI.xcframework ] || { echo "Run tools/bootstrap.sh first."; exit 1; }
# The apps show Apps/Shared/ThirdPartyNotices.txt (Acknowledgements); it must match the locked dependencies and be committed.
tools/notices.sh >/dev/null
if [ -n "$(git status --porcelain -- Apps/Shared/ThirdPartyNotices.txt)" ]; then
  echo "Apps/Shared/ThirdPartyNotices.txt changed or isn't committed: review it (git diff), commit it, then run this again."
  exit 1
fi
[ -n "$(git status --porcelain)" ] && echo "note: the working tree has uncommitted changes; they go into this build."
xcodegen -q

step "Mac app (Release $VERSION, build $BUILD)"
wait_for_build_slot
xcodebuild -quiet -project bit.xcodeproj -scheme BitMac -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED_RELEASE" MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" build 2>&1 | quiet
MAC_APP="$DERIVED_RELEASE/Build/Products/Release/bit.app"
SIGN_INFO=$(codesign -dvv "$MAC_APP" 2>&1)
if echo "$SIGN_INFO" | rg -q 'Signature=adhoc' || ! echo "$SIGN_INFO" | rg -q '^Authority=Apple Development'; then
  echo "The Mac app isn't signed with an Apple Development certificate (set DEVELOPMENT_TEAM in Config/Local.xcconfig)."
  exit 1
fi
codesign --verify --deep --strict "$MAC_APP"
IDENTITY=$(echo "$SIGN_INFO" | rg -m1 '^Authority=' | cut -d= -f2-)
MAC_MIN=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$MAC_APP/Contents/Info.plist")
echo "signed: $IDENTITY ($(echo "$SIGN_INFO" | rg '^TeamIdentifier=' | cut -d= -f2))"

# Always bit.dmg: the site links to releases/latest/download/bit.dmg.
step "bit.dmg"
DMG="$OUT/bit.dmg"
STAGE=$(mktemp -d -t bit-dmg)
trap 'rm -rf "$STAGE"' EXIT
ditto "$MAC_APP" "$STAGE/bit.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname bit -srcfolder "$STAGE" -fs HFS+ -format ULMO "$DMG"
codesign --sign "$IDENTITY" "$DMG"
DMG_BYTES=$(stat -f %z "$DMG")

step "Sparkle signature and appcast.xml"
SPARKLE_BIN="$DERIVED_RELEASE/SourcePackages/artifacts/sparkle/Sparkle/bin"
# generate_keys made the Keychain item, so it reads it without asking; sign_update would get a Keychain prompt.
# The key passes through a file only this user can read, in a fresh folder, removed right after.
KEY_DIR=$(mktemp -d -t bit-sparkle)
chmod 700 "$KEY_DIR"
trap 'rm -P "$KEY_DIR/key" 2>/dev/null || true; rm -rf "$KEY_DIR" "$STAGE"' EXIT
(umask 077; "$SPARKLE_BIN/generate_keys" --account "$KEY_ACCOUNT" -x "$KEY_DIR/key" >/dev/null)
ED_SIG=$("$SPARKLE_BIN/sign_update" --ed-key-file - -p "$DMG" < "$KEY_DIR/key")
"$SPARKLE_BIN/sign_update" --ed-key-file - --verify "$DMG" "$ED_SIG" < "$KEY_DIR/key"
rm -P "$KEY_DIR/key"
PUB_KEY=$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$MAC_APP/Contents/Info.plist")
[ "$PUB_KEY" = "$("$SPARKLE_BIN/generate_keys" --account "$KEY_ACCOUNT" -p)" ] || { echo "SUPublicEDKey doesn't match the Keychain key"; exit 1; }
cat > "$OUT/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>bit</title>
    <link>$REPO/releases</link>
    <item>
      <title>bit $VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MAC_MIN</sparkle:minimumSystemVersion>
      <description><![CDATA[<p>What's new: <a href="$REPO/releases/tag/$TAG">$REPO/releases/tag/$TAG</a></p>]]></description>
      <enclosure url="$REPO/releases/download/$TAG/bit.dmg" length="$DMG_BYTES" type="application/octet-stream" sparkle:edSignature="$ED_SIG"/>
    </item>
  </channel>
</rss>
XML
xmllint --noout "$OUT/appcast.xml"

step "bit.ipa (unsigned)"
wait_for_build_slot
xcodebuild -quiet -project bit.xcodeproj -scheme BitiOS -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_RELEASE" MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build 2>&1 | quiet
IOS_APP="$DERIVED_RELEASE/Build/Products/Release-iphoneos/bit.app"
IOS_MIN=$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$IOS_APP/Info.plist")
IOS_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$IOS_APP/Info.plist")
mkdir -p "$STAGE/ipa/Payload"
ditto "$IOS_APP" "$STAGE/ipa/Payload/bit.app"
rm -f "$OUT/bit.ipa"
(cd "$STAGE/ipa" && zip -qry -X "$OUT/bit.ipa" Payload)
IPA_BYTES=$(stat -f %z "$OUT/bit.ipa")

step "sidestore.json"
# A SideStore/AltStore source, served at bit.injoon5.com/sidestore.json. Earlier versions stay listed.
SITE_SOURCE="$ROOT/Site/web/public/sidestore.json"
LOCAL_NET=$(/usr/libexec/PlistBuddy -c 'Print :NSLocalNetworkUsageDescription' "$IOS_APP/Info.plist")
python3 - "$SITE_SOURCE" "$OUT/sidestore.json" <<PY
import json, sys, os
site, out = sys.argv[1], sys.argv[2]
version = {
    "version": "$VERSION",
    "buildVersion": "$BUILD",
    "date": "$(date -u +%Y-%m-%d)",
    "localizedDescription": "$REPO/releases/tag/$TAG",
    "downloadURL": "$REPO/releases/download/$TAG/bit.ipa",
    "size": $IPA_BYTES,
    "minOSVersion": "$IOS_MIN",
}
source = json.load(open(site)) if os.path.exists(site) else None
if not source:
    source = {
        "name": "bit",
        "identifier": "com.injoon5.bit.source",
        "subtitle": "Markdown notes for Mac and iPhone.",
        "website": "https://bit.injoon5.com",
        "iconURL": "https://bit.injoon5.com/apple-touch-icon.png",
        "apps": [{
            "name": "bit",
            "bundleIdentifier": "$IOS_ID",
            "developerName": "injoon5",
            "subtitle": "Markdown notes for Mac and iPhone.",
            "localizedDescription": "A notes app where every page is Markdown. Syncs with your Mac nearby, or through your own server.",
            "iconURL": "https://bit.injoon5.com/apple-touch-icon.png",
            "category": "productivity",
            "versions": [],
            "appPermissions": {"entitlements": [], "privacy": {"NSLocalNetworkUsageDescription": "$LOCAL_NET"}},
        }],
        "news": [],
    }
app = source["apps"][0]
app["bundleIdentifier"] = "$IOS_ID"
app["versions"] = [version] + [v for v in app.get("versions", []) if v.get("version") != "$VERSION"]
text = json.dumps(source, indent=2, ensure_ascii=False) + "\n"
for path in (site, out):
    open(path, "w").write(text)
PY

mb() { awk -v b="$1" 'BEGIN { printf "%.1f MB", b / 1000000 }'; }
step "done: $OUT"
echo "bit.dmg           $(mb "$DMG_BYTES") ($DMG_BYTES bytes), macOS $MAC_MIN or later"
echo "bit.ipa           $(mb "$IPA_BYTES") ($IPA_BYTES bytes), iOS $IOS_MIN or later, $IOS_ID"
echo "appcast.xml       build $BUILD, EdDSA-signed"
echo "sidestore.json    also in Site/web/public/ (deploy the site after publishing the release)"
echo
echo "Check the files, then (this script doesn't run it):"
echo "  git tag $TAG && git push origin $TAG"
echo "  gh release create $TAG --draft --title \"bit $VERSION\" --generate-notes \\"
echo "    \"$DMG\" \"$OUT/bit.ipa\" \"$OUT/appcast.xml\""
echo "Publishing the draft makes it latest, and Sparkle reads appcast.xml from it."
