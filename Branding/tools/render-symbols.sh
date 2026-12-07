#!/bin/zsh
# Compiles symbols/*.svg into a scratch asset catalog with actool (which checks
# the templates) and renders them, and the SF Symbols they sit beside, to
# src/symbols/img/ for the preview page. Then: node render.mjs symbols
set -euo pipefail
B=${0:a:h:h}; T=$(mktemp -d); mkdir -p $T/A.xcassets $T/b.bundle/Contents/Resources
print '{"info":{"author":"xcode","version":1}}' > $T/A.xcassets/Contents.json
names=()
for f in $B/symbols/*.svg; do
  n=${f:t:r}; names+=$n; mkdir $T/A.xcassets/$n.symbolset; cp $f $T/A.xcassets/$n.symbolset/
  print "{\"info\":{\"author\":\"xcode\",\"version\":1},\"symbols\":[{\"filename\":\"$n.svg\",\"idiom\":\"universal\"}]}" > $T/A.xcassets/$n.symbolset/Contents.json
done
xcrun actool --compile $T/b.bundle/Contents/Resources --platform macosx --minimum-deployment-target 14.0 \
  --warnings --errors --notices --output-format human-readable-text $T/A.xcassets
print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.ij5.bit.symbols</string></dict></plist>' > $T/b.bundle/Contents/Info.plist
swift $B/tools/render-symbols.swift $T/b.bundle $B/src/symbols/img ${(j:,:)names} \
  circle,circle.dashed,magnifyingglass,trash,checklist,checkmark.circle,equal.circle,square.grid.2x2,doc,doc.text.magnifyingglass,tray,clock
rm -rf $T
