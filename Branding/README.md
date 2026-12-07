# bit: branding

Source files and renders for bit's marks, icons, cards and stationery.
Wired in: the refined app icon (`Apps/Shared/AppIcon.icon`), the Debug icon (`Apps/Shared/AppIcon-Debug.icon`, Debug
builds only, set in `project.yml`), the share-card layout and the wordmark's i in `ShareCard.swift`, the server's
`apple-touch-icon.png`, `og.png` (site default, for the homepage to come) and `badge.svg`/`badge-dark.svg` (share-page
footer, the server's `badge` feature), and the README banner. Not applied: the debug favicon.

`npm install` here first (Playwright for `render.mjs`; it uses a cached Playwright Chromium).

## Build

- `node build-svg.mjs` writes `svg/`, `debug-icon/*.svg`, `refined/` and `src/_shared/apple-curves.js` from `src/_shared/marks.js` (the one geometry source).
- `python3 tools/outline-badge.py` writes the two badge SVGs with the label outlined. Needs `pip install fonttools brotli`.
- `node render.mjs [filter]` renders `src/<category>/<name>.html` to `out/<category>/<name>.png`. Earlier renders are kept in `process/`.

Type: Allo for display and Latin (headlines at `ROND` 100), Pretendard for Korean and for all small text (about 14 px and under, Latin included).
Icon shapes use Apple's continuous corner from `apple-curves/paths.json`.

## Must-haves

| Asset | Size | Purpose |
| --- | --- | --- |
| `debug-icon/ring.svg`, `caret.svg` | 1024 | Icon Composer layers for the Debug icon (d). `canon-size/` holds the same at today's glyph size |
| `debug-icon/colors.md` | | display-p3 fills: background, caret, ring; light, dark, tinted |
| `debug-icon/preview.png` (source `src/debug-icon/preview.html`) | 1600×900 | Debug next to the real icon, light and dark, down to 16 px |
| `out/og/site-default.png` | 1200×630 | Default OG image for bit.injoon5.com |
| `out/og/share-card-{en,ko,mixed,long,dark}.png` | 1200×630 | Share-page OG card template with sample titles. Layout in `src/_shared/share-card.css` |
| `out/og/github-social.png` | 1280×640 | GitHub social preview |
| `out/favicon/apple-touch-icon.png` | 180×180 | Touch icon, full bleed (iOS rounds it) |
| `out/favicon/apple-touch-icon-debug.png` | 180×180 | Same for a dev server |
| `svg/favicon-debug.svg` | vector | Debug favicon: the d on a cobalt tile |
| `out/favicon/sheet.png` | 1600×690 | Favicons in tabs, touch icons masked |

## Refined existing marks

See `refined/README.md` and `out/refined/before-after.png`.

| Asset | Change |
| --- | --- |
| `refined/AppIcon/ring.svg`, `caret.svg`, `colors.md` | Glyph 9/8 larger; colors unchanged |
| `refined/wordmark.svg` | The i moved 6 units left |

## Marks (`svg/`)

| Asset | Size | Purpose |
| --- | --- | --- |
| `wordmark.svg`, `-dark`, `-auto` | 872×608 | Wordmark on light, on dark, and following `prefers-color-scheme` |
| `wordmark-mono-ink.svg`, `-mono-white` | 872×608 | One colour |
| `wordmark-knockout.svg` | 1256×992 | Wordmark cut out of an ink plate, for stamps |
| `mark-b.svg`, `-dark`, `-mono-ink`, `-mono-white` | 400×608 | The b alone (favicon geometry) |
| `mark-d-debug.svg` | 400×608 | The d alone, debug blues |
| `icon-tile.svg`, `-dark`, `-debug`, `-debug-dark` | 1024 | Flat sRGB icon tiles for the web |
| `lockup.svg`, `-dark` | 2240×1024 | Icon tile and wordmark on one baseline |
| `badge-shared-with-bit.svg`, `-dark` | 162×36 | "Shared with bit" footer badge, label outlined; wordmark centred and set by eye. The shared-baseline alternative is in `process/explorations/badge-baseline/` |
| `stickers/*.svg` | vector | bit, new-note, search, in-sync, offline, pinned |

## Everything else (`out/`)

| Asset | Size | Purpose |
| --- | --- | --- |
| `readme/banner-light.png`, `-dark` | 2560×640 (1280×320 @2x), transparent corners | README header |
| `avatar/avatar-light.png`, `-dark` | 1024 | Profile picture; safe for a circular crop |
| `wallpaper/mac-light.png`, `-dark` | 5120×3200 | Mac wallpaper |
| `wallpaper/iphone-light.png`, `-dark` | 1206×2622 | iPhone wallpaper; the mark sits below the clock |
| `badge/shared-with-bit-light.png`, `-dark` | 486×108 (162×36 @3x) | Raster of the badge |
| `stickers/sheet.png` | 1600×940 | The six stickers |
| `brand-sheet/1-marks.png` | 1600×1250 | Construction of b, d and the wordmark |
| `brand-sheet/2-color-type.png` | 1600×1110 | Colors; Allo axes; Pretendard Korean |
| `brand-sheet/3-use.png` | 1600×1180 | Clear space, smallest sizes, grounds, don'ts |
| `print/letterhead.png` | 1588×2246 (A4 @2x) | Letterhead or printed note |
| `test/*`, `process/` | | Explorations and earlier renders, not deliverables |

## Suggested wiring

1. Debug icon: a second `.icon` bundle for the Debug configuration from `debug-icon/ring.svg`, `caret.svg` and `colors.md` (1024 layers).
2. App icon: swap `Apps/Shared/AppIcon.icon/Assets/ring.svg` and `caret.svg` for `refined/AppIcon/` (1024). If not taken, use `debug-icon/canon-size/` for step 1.
3. Wordmark: in `ShareCard.drawWordmark`, i rect x 484 → 478 and tittle centre x 526 → 520.
4. Share OG card (1200×630): add the hairline (2 px, `#E7E4DF`, 164 up from the bottom, margins 88), the wordmark at 48 tall, the server's host at the lower right (22 px, `#A9A9AE`), and the caret after an uncut title (9×66, radius 5, juhong). Title 68/80, three lines. Both apps ship Allo (Apps/Shared/Fonts) and Pretendard for it.
5. Server: `out/og/site-default.png` as the site's `og:image` (1200×630); `out/favicon/apple-touch-icon.png` as `apple-touch-icon` (180×180); `svg/favicon-debug.svg` as the favicon under `wrangler dev`; `svg/badge-shared-with-bit.svg` (162×36) in the share-page footer, the `-dark` one under `prefers-color-scheme: dark`.
6. GitHub: `out/og/github-social.png` (1280×640) as the social preview; `out/readme/banner-*.png` at the top of the README in a `<picture>` at width 640.

## Launch, empty states, not-found page

| Asset | Purpose |
| --- | --- |
| `launch/Launch.xcassets` (`LaunchMark`, 50×76 pt, light and dark) | The static launch screen's image, the first frame of `Apps/iOS/LaunchAnimation.swift`. Not wired: needs `UILaunchScreen: { UIImageName: LaunchMark }` and the catalog in the iOS target |
| `process/launch/` | Recordings of the launch animation, every frame tiled (`frames-*.png`), contact sheets and reports |
| `symbols/bit.{empty,search,trash,checkmark,same}.svg` | SF Symbols templates (v3.0, Ultralight/Regular/Black, small scale) for the iPhone's empty states. `node tools/build-symbols.mjs` writes them; `tools/render-symbols.sh` compiles them with actool and renders `src/symbols/img/` |
| `out/symbols/preview.png` (source `src/symbols/preview.html`) | The symbols at four weights beside SF Symbols, and in empty states |
| `share/not-found.html` (source `src/share/not-found.html`) | The page for a share link that isn't shared: self-contained, light and dark. `node tools/shoot-not-found.mjs` writes `out/share/not-found-{phone,desktop}-{light,dark}.png` |

`Server/src/notFound.ts` is generated from `share/not-found.html`: `python3 -c "import json;open('../Server/src/notFound.ts','w').write('// Generated from Branding/share/not-found.html; edit the source there.\\nexport const NOT_FOUND_HTML = '+json.dumps(open('share/not-found.html').read(),ensure_ascii=False)+';\\n')"` from `Branding/`.
