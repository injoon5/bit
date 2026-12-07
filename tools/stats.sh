#!/bin/bash
# Usage counts from GitHub Releases, without telemetry: downloads of bit.dmg and bit.ipa per release, and appcast.xml
# downloads. Sparkle fetches appcast.xml from the latest release once a day per Mac, so its count grows by about the
# number of Macs that ran bit that day. Run it on two days and subtract. Needs `gh` signed in.
# Usage: tools/stats.sh
set -euo pipefail
REPO=injoon5/bit
printf '%-10s %8s %8s %10s\n' release dmg ipa appcast
gh api "repos/$REPO/releases" --paginate --jq '.[] | [.tag_name,
  ((.assets[] | select(.name == "bit.dmg") | .download_count) // 0),
  ((.assets[] | select(.name == "bit.ipa") | .download_count) // 0),
  ((.assets[] | select(.name == "appcast.xml") | .download_count) // 0)] | @tsv' |
  while IFS=$'\t' read -r tag dmg ipa appcast; do printf '%-10s %8s %8s %10s\n' "$tag" "$dmg" "$ipa" "$appcast"; done
echo
echo "SideStore source fetches: Cloudflare dashboard › bit-site › Metrics (path /sidestore.json)."
echo "Site visits and clicks: onedollarstats."
