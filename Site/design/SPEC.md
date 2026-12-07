# bit.injoon5.com: build spec

Design for the bit website, in English and Korean. This folder is the design; the Astro + Tailwind v4 site is built from it.

## What is here

| Path | What |
|---|---|
| `pages/*.html`, `pages/ko/*.html` | Static mockups of every page. Open them from disk. |
| `pages/site.css`, `pages/site.js` | The mockups' styles and behaviour. The reference for exact values. |
| `tokens.css` | The Tailwind v4 theme (`@theme`), fonts and dark values. Import it after `@import "tailwindcss"`. |
| `components.md` | Every component: states, values, Tailwind classes, motion. |
| `copy/en.md`, `copy/ko.md` | All copy, generated from `src/en.mjs` and `src/ko.mjs`. Written to `refs/english-style-apple.md` and `refs/korean-style-apple.md`; see Copy rules below. |
| `shots/` | Real captures of the app. `shots/crops/` are crops of them; `shots/print/` are the app's PDFs as PNG; `shots/share-*` are real share pages in a browser. |
| `og/` | Open Graph images, one per page and language. |
| `renders/` | Every page at 1440 and 390 wide, light and dark. |
| `src/`, `build.mjs`, `render.mjs`, `tools/` | The generator and tools that wrote the above. Not part of the site. |

Regenerate: `node build.mjs` (pages and copy), `node render.mjs` (renders, overwritten in place; `--archive` first moves the old ones to `Branding/process/site/<n>/`), `node tools/og.mjs`, `python3 tools/crops.py`, `node tools/shoot-share.mjs <name>=<url> …`. Check behaviour with `node tools/check.mjs` and record motion with `node tools/record.mjs <dir>`. They use Playwright from `Branding/node_modules`.

## Pages and routes

| Page | English | Korean | Mockup | OG image |
|---|---|---|---|---|
| Home | `/` | `/ko` | `index.html` | `og/home-*.png` |
| Features | `/features` | `/ko/features` | `features.html` | `og/features-*.png` |
| Download | `/download` | `/ko/download` | `download.html` | `og/download-*.png` |
| Self-host guide | `/self-host` | `/ko/self-host` | `self-host.html` | `og/selfhost-*.png` |
| Privacy | `/privacy` | `/ko/privacy` | `privacy.html` | `og/privacy-*.png` |
| Changelog | `/changelog` | `/ko/changelog` | `changelog.html` | `og/changelog-*.png` |
| Not found | `404` | `404` under `/ko` | `404.html` | home image |
| Server page | served by each self-hosted Worker at `/`, not by this site | | `server.html`, `server-setup.html` | none |

- The home page is short on purpose; the Features page carries the rest. Both end with the same "Get bit" rows. The home page's "More in bit" index links to the Features sections `#editor`, `#collections`, `#merge`, `#share`, `#print`, `#agents`.
- The nav calls the self-host guide "Server" (서버). Its route stays `/self-host`.
- Anchors in use: `/download#s2` (iPhone), `/self-host#s5` (Updating), `/self-host#protocol`. Give the sections readable ids when building (`#iphone`, `#updating`) and keep the links pointing at them.
- Every page has `<link rel="alternate" hreflang>` to its other language. The header's language link goes to the same page in the other language.
- `<html lang>` is `en` or `ko`. Korean words inside English copy carry `lang="ko"`.
- The Changelog is a template with three sample releases. Build it from a content collection: version, ISO date, optional "needs server" note, and groups of New / Changed / Fixed / Server.

## Assets to copy

| From | To | Used for |
|---|---|---|
| `Branding/fonts/` (Allo and Pretendard variable woff2) | `/fonts/` | `tokens.css` expects `/fonts/…`; check the two `@font-face` paths |
| `Branding/svg/` wordmark and b mark | inline SVG | header, footer, 404; the stem is `fill: var(--color-caret)` |
| `Branding/out/favicon/` | site root | favicon set |
| `Site/design/shots/**` | `src/assets/shots/` | every capture; let Astro's image pipeline make AVIF/WebP at 1x and 2x |
| `Site/design/og/*.png` | `/og/` | `og:image`, 2400 × 1260 |
| `Site/design/pages/deploy-button.svg` | `/` | Cloudflare's Deploy button, from deploy.workers.cloudflare.com/button |

Preload the Allo variable font on every page and Pretendard on Korean pages. The mockups load fonts with `font-display: block` only so renders are stable; ship `swap`.

## Image sizes

| Image | Source px | Shown at (1440 layout) | Notes |
|---|---|---|---|
| Mac windows `mac-*.png` | 2240 × 1520 | up to 1080 wide (hero), 1068 (sync), 1200 (features) | transparent corners; keep PNG alpha or use WebP/AVIF with alpha |
| iPhone `iphone-*.png` | 1206 × 2622 | 229 wide in the sync pair, 263 on the Today stage | |
| `crops/find-*.png` | 1550 × 1010 | 690 wide (body text about 13px) | ≤760px: shown at 200% width, left part only |
| `share-*.png` | 1200 × 1520 | 460 wide, cut off by its stage | |
| `print/*.png` | 1414 × 2000 | 460 wide, cut off by its stage | flattened on white |

Always set `width` and `height`. Only the hero image loads eagerly. Each capture has a light and a dark file, chosen with `<picture><source media="(prefers-color-scheme: dark)">`. Print sheets have one file: paper stays white.

Which capture each language shows is in the copy objects (`shots` in `src/en.mjs`, `src/ko.mjs`): the Korean pages use the Korean page "올림픽이 남긴 것" as the hero, the shared page "한국어로 쓰기" and the Korean Report sheet. The app has no Korean interface, so the sidebar and buttons in Korean captures are English, and the Tables, Winter reading, Reading log and Today captures are the same on both languages.

## Interactive behaviour

All of it is in `pages/site.js` (about 120 lines, no dependencies). Keep it as one small script or Astro islands without a framework. `node tools/check.mjs` exercises every item below against the mockups.

1. **Header hairline** after 8px of scroll.
2. **Copy buttons** (`data-copy`): copy, swap the label to "Copied" for 1.6s.
3. **Table of contents**: one marker (`.toc-mark`) slides to the section in view.
4. **Markdown demo** on the home page. Lines render markdown; the focused line shows its source. A click on a checkbox ticks it without opening the line. Ignore key handling while `event.isComposing`.
5. **Scroll motion**: elements with `data-reveal` rise in once (skipped under `prefers-reduced-motion`). The merge figure plays once in view and again from Replay: two versions, then one merged page; under reduced motion it cross-fades instead of sliding. Its timeline is in components.md. In `renders/` it is shown in its script-less layout (both versions, the merged page under them), because a still can't show the motion; `node tools/record.mjs <dir>` records it. A reveal must also fire for anything the reader jumps past (the observer's root margin reaches far above the viewport), so an anchor link never leaves a blank. Details and timings: `components.md`, Motion summary.
6. The mobile menu is a `<details>`; no script.

The site sets no cookies and loads no analytics, no third-party scripts and no fonts from other hosts. The Privacy page says so; keep it true.

## Captures: how each was made

Every image of bit is a real capture of the running app on fixture data. Nothing is redrawn. The app was built from this repository; the Mac shots use the Release build, the iPhone shots the Debug build in the iPhone 17 Simulator.

Rules when retaking: a scratch database only (never the real store); the Mac window must be frontmost when captured (coloured traffic lights); if a Keychain prompt for `dev.ij5.bit.sync` appears, click Deny; quit the scratch app afterwards; no Mac captures between 00:00 and 08:00.

### Mac (window 1120 × 760pt, 2x → 2240 × 1520px)

```sh
APP=build/dd/Build/Products/Release/bit.app/Contents/MacOS/bit
DB=<scratch dir>/demo.sqlite          # first launch only: add  -BitDemo YES  to fill it with the demo pages
"$APP" -BitDatabase "$DB" -ApplePersistenceIgnoreState YES -BitPage "<page>" \
  -BitAppearance <light|dark> -BitWindowSize 1120x760 [-BitCaretAfter "highlights"] &
pid=$!; sleep 3
osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true"
sleep 1.8; tools/shot.sh $pid Site/design/shots/<name>-<light|dark>.png - 0; kill $pid
```

| File (`-light`, `-dark`) | `-BitPage` | Extra | Used on |
|---|---|---|---|
| `mac-writing` | `Writing in bit` | | home hero (English) |
| `mac-olympics` | `올림픽` | | home hero (Korean) |
| `mac-quickopen` | `한국어로` | `-BitShow quickopen -BitQuery "ㅎㄱ"` | source of `crops/find` (home, Korean) |
| `mac-reading` | `Reading log` | | home, sync |
| `mac-caret`, `mac-korean` | | | not used now |
| `mac-tables` | `Tables and math` | | features, editor |
| `mac-winter` | `Winter reading` | | features, collections |
| `mac-today` | `today` | | not used yet |
| `mac-kyoto` | `Kyoto in spring` | | not used yet |

Crops (`python3 tools/crops.py`, source pixels left, top, right, bottom): `crops/find` = `mac-quickopen` (470, 130, 2020, 1140).

Don't use `-BitShow completion` on the demo database you capture from: it types into the open page and the text stays.

### iPhone (iPhone 17 Simulator, 402 × 874pt, 3x → 1206 × 2622px)

```sh
~/go/bin/simslim on <udid> --except photos            # the existing iPhone 17; never create another
xcrun simctl install <udid> build/DerivedData/Build/Products/Debug-iphonesimulator/bit.app
agent-device settings appearance <light|dark>          # the command device_open returns
agent-device open dev.ij5.bit --relaunch --launch-args -BitDatabase --launch-args site-demo.sqlite \
  --launch-args -BitDemo --launch-args YES [--launch-args -BitPage --launch-args "<page>"]
agent-device screenshot Site/design/shots/<name>-<light|dark>.png --pixel-density 3
```

| File | Launch | Used on |
|---|---|---|
| `iphone-reading` | `-BitPage "Reading log"` | home, sync |
| `iphone-today` | `-BitPage today` | home, today (retaken 7 Dec after the row-overlap fix) |
| `iphone-writing` | `-BitPage "Writing in bit"` | not used yet |
| `iphone-korean` | `-BitPage "한국어로 쓰기"` | not used yet |
| `iphone-library` | no page | home, native |
| `iphone-tasks` | `-BitShow tasks` | not used yet |

Quit the Simulator afterwards.

### Print sheets

The app's own Typst PDFs, turned into PNG and flattened on white:

```sh
"$APP" -BitDatabase <scratch dir>/fx.sqlite -BitFixture YES -BitBackground YES -BitExportPDF <dir>/out.pdf -BitTemplate all
sips -s format png --resampleHeight 2000 <dir>/<template>.pdf --out <template>.png    # then composite on white
```

Used: `simple-serif-en` (English features page), `report-ko` (Korean). One sheet per page, shown from the top and cut off by its stage.

### Share page

A real share: a page shared from the scratch app to a local server, opened in Chromium. Nothing is published; the server and its data live in the scratch directory.

```sh
cd Server && npx wrangler dev --port 8871 --persist-to <scratch dir>/wrangler-state &      # needs Server/.dev.vars with DEV_AUTH=1
"$APP" -BitDatabase <scratch dir>/share.sqlite -ApplePersistenceIgnoreState YES -BitBackground YES \
  -BitServer http://127.0.0.1:8871 -BitDevSignIn YES -BitSharePage "Writing in bit:snapshot"   # prints BITSHARE <title> <url>; then kill it
node Site/design/tools/shoot-share.mjs writing=<url> korean=<url of "한국어로:snapshot">    # 600 × 760 CSS px at 2x, light and dark
pkill -f "wrangler.*--port 8871"
```

`share.sqlite` is a copy of the demo database. Used: `share-writing` (English), `share-korean` (Korean).

## Things that are not obvious

- **The two shadow tokens are lists.** `--drop-shadow-window` and `--drop-shadow-paper` hold several comma-separated shadows; Tailwind's `drop-shadow-window` utility expands each into its own `drop-shadow()`. In plain CSS write one `drop-shadow()` per layer, as `pages/site.css` does at the bottom.
- **Dark values** live in `@layer base` under `prefers-color-scheme: dark` in `tokens.css`. There is no theme toggle; the site follows the system.
- **The app's caret is the system blue; the site's caret is vermilion.** That is the brand's stem, used on the site only. Captures are not recoloured.
- **Phone-width windows are crops** made with CSS from the same files (see `components.md`, Captures). If the image pipeline can do art direction, cut real crops instead. At phone width the sync picture shows the iPhone alone.
- **The hero uses the real window, not a photographed MacBook.** It stays sharp edge to edge and follows light/dark. Photographs (rendered from real full-screen captures in `shots/beauty/`, Release build, Desktop with only bit, window at {216, 166}) go below it: a full-width band on home (en: `photo-hero-close`, ko: `beauty/photo-korean-macro`) and `beauty/photo-math-macro-dark` under the editor shot on Features. They are single files (each has its own room light), served by `Photo.astro` from `Site/web/src/assets/photos/`. The raw captures are git-ignored.
- **Korean** line breaks rely on `word-break: keep-all`; don't insert `<br>` into Korean headings. Korean headings are set in Pretendard throughout, Latin words included.
- **Italic** exists in neither font. `font-synthesis: none` is set site-wide and lifted only for `<i>` inside the demo.
- **The server page** is built separately into the Worker (`Server/`), as one self-contained file. The mockup shows `bit-server.you.workers.dev` and the code `7Q4K-M2XD-9TPA` as stand-ins.

## Placeholders to replace before launch

| Placeholder | Where |
|---|---|
| Version `1.0` / `1.0.2`, `bit-1.0.dmg, 18 MB`, release dates and notes | Download, Changelog |
| `https://github.com/injoon5/bit/releases/latest/download/bit.dmg` | every "Download for Mac" |
| `https://bit.injoon5.com/sidestore.json` | Download, SideStore source |
| `ghcr.io/injoon5/bit-server` | Self-host, Docker |
| Deploy button URL (`deploy.workers.cloudflare.com/?url=…/tree/main/Server`) | Self-host |
| "Last changed 7 December 2026" | Privacy |

## Copy rules

Both languages follow the Apple style notes in `refs/`. The short version, for anything added later:

- **English:** sentence case. "Mac" and "iPhone" take no article and no possessive. "Markdown" is capitalized; "bit" never is, and no sentence starts with it where that can be avoided. Serial comma, curly quotes, `Wi‑Fi` with a non-breaking hyphen, units closed up (`1GB`), menu paths as `Settings > Sync`. A headline that makes a claim ends with a period; a label (page titles, the sync modes, list labels, buttons) has none.
- **Korean:** headlines end in a noun or a phrase, with a period. Body text is 합니다체; no 해요체 anywhere. Buttons are a noun or "~하기" with no period. Captions end in a noun ("직접 운영하는 서버 필요."). Mac, iPhone, iPad, Markdown, Wi‑Fi, App Store stay in Latin letters, with the particle chosen by how the word is read (Mac과, iPhone을, bit은). No middle dots, colons or dashes in running text.
- **Interface names** are quoted as the app shows them. The app is English only, so Korean pages write `Settings > Sync`, ‘Self-hosted’, ‘Local only’, ‘Snapshot’, ‘Live’.
- Technical terms are named, not explained: Cloudflare Worker, Durable Object, R2, Typst, MCP, end-to-end encryption.

## Not real yet, or not checked against the app

| What | State |
|---|---|
| The merge figure | An animated HTML diagram, labelled "Mac, offline", "iPhone, offline", "After sync". Not a capture. Its example (a Status field set at 9:41 and 9:47, two paragraphs) is made up; the rules it shows are bit's. |
| Browser window around the share page | Drawn (three grey dots and an address field), as the owner allowed. The page inside is a real share page. The address `notes.example.com/s/…` is an example, not the address it was captured from. |
| "Native" section | Facts checked in this checkout: no `WebKit` import in Apps or Packages, AppKit and UIKit view controllers, TextKit 2. A few screens (Settings, some Library cells) use SwiftUI, so the copy does not say "no SwiftUI". "Opens fast" has no number behind it. |
| The live demo | HTML, captioned "Live demo". Not the app. |
| Setup code, recovery code, QR pairing, "Self-hosted", "Local only", "Add Device" | The copy describes them, but the Sync settings in this checkout show only Sign In and a device list. Confirm the wording against the app before launch. |
| "One click" server setup, Docker image, SideStore source, Sparkle updates, 11 MCP tools | Stated in the copy; none was run or counted for this design. |
| Korean interface | There is none. Korean captures show Korean notes in the English interface. |
| Share page in dark | Real, but inline math draws on a white box in the dark share page (see the shared "올림픽이 남긴 것"). That page is not shown on the site; the app bug stands. |

