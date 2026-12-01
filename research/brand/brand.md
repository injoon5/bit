# bit brand guide

The name is always lowercase: **bit**. This guide covers the mark, the wordmark, the colour, the app icon and where each one goes.
Everything here is generated from one script, [tools/build.py](tools/build.py), so the numbers below and the files agree.

![The app icon in its six renditions](icon-renders/sheet-iOS.png)

## The idea

A lowercase b is a one and a zero: a straight stroke and a ring. Those are the two values of a bit. In a notes app the straight
stroke is also the insertion point, the caret that waits where the next word goes. So the mark is a caret standing in front of a
ring, and together they read as the b of bit. The caret is the only coloured thing; the ring and all the words are ink. That is
the product too: plain text on a quiet page, and one live point where you write. A second reading comes free: in Korean, 빛 (said
"bit") means light, and it is also the ending that names a colour (주홍빛, vermilion). The caret is the light on the page.

## The mark

![The mark on paper and on night](images/mark.png)

| File | Use |
| --- | --- |
| [mark.svg](mark.svg) | On light backgrounds: juhong caret, ink ring |
| [mark-dark.svg](mark-dark.svg) | On dark backgrounds: the brighter juhong, an off-white ring |
| [mark-mono.svg](mark-mono.svg) | One colour (`currentColor`), for stamps, tinted contexts and print |
| [favicon.svg](favicon.svg) | The mark with its own margin; follows the page's colour scheme |

Construction, on an 8 px grid of a 400 × 608 box:

![Construction of the mark](images/construction.png)

- **Caret**: 112 wide, 608 tall, both ends fully round. It runs 32 below the baseline, as an insertion point does. That foot is
  what makes it a caret and not only a letter's stem.
- **Ring**: 400 across with a 112 stroke, so the counter is 176. It sits on the baseline and its left edge lines up with the
  caret's left edge; the counter touches the caret's right edge exactly.
- The caret is always in front of the ring.
- In the flat mark the caret is solid. In the app icon it is glass, and the ring shows through it (see the app icon below).
  Don't imitate that overlap in flat artwork.

## The wordmark

![The wordmark, light and dark](images/wordmark.png)

[wordmark.svg](wordmark.svg) is the light variant (for light backgrounds) and [wordmark-dark.svg](wordmark-dark.svg) the dark
one. It is a drawing, not a font: the same construction as the mark in a regular weight (stroke 84 on the same 400 x-height),
because three letters at the icon's weight read as loud.

- **b** is the mark: the juhong caret and an ink ring.
- **i** is a stem of x-height with a round tittle, a little wider than the stem (96 against 84), its top just under the caret's.
- **t** is a shorter stem that turns into a foot, with a slightly lighter bar (72) hung from the x-height line.
- Spacing: 84 from the bowl to the i, 104 from the i to the t's stem. Don't re-space or re-draw the letters.
- Only the caret is coloured. The rest is ink on light and off-white on dark.

When bit is written in running text or in the interface it is set in the system font (SF Pro), lowercase, with no special
treatment. The wordmark is for places where the name stands alone: the share page footer, the Open Graph image, a README header.

## Colour

One primary: **juhong** (주홍), vermilion, the red of a seal pressed on a finished page. The neutrals are ink and paper.

| Name | Where | sRGB | Display P3 |
| --- | --- | --- | --- |
| Juhong | the caret on light | `#F53B12` (245, 59, 18) | `color(display-p3 0.95 0.27 0.13)` |
| Juhong, dark | the caret on dark | `#FF5A2B` (255, 90, 43) | `color(display-p3 1 0.38 0.22)` |
| Juhong, text | small text and links on white | `#D0340F` (208, 52, 15) | `color(display-p3 0.752 0.258 0.141)` |
| Ink | the ring and letters on light | `#1B1B1F` | `color(display-p3 0.105 0.105 0.12)` |
| Ink, dark | the ring and letters on dark | `#F0F0F2` | `color(display-p3 0.94 0.94 0.95)` |
| Paper | light background | `#FFFFFF` to `#F8F7F5` (top to bottom, icon only) | `1 1 1` to `0.972 0.968 0.96` |
| Night | dark background | `#232122` to `#0F0F0F` (icon), `#161516` flat | `0.135 0.13 0.132` to `0.06 0.057 0.057` |

The P3 values are the real ones (the icon uses them); P3 juhong is outside sRGB, so the sRGB column is the nearest colour that
keeps the hue, not a clipped conversion.

How it behaves:

- **Light**: juhong `#F53B12` on paper. Contrast with white is 3.8:1, enough for the mark and for large type, not for body
  text. For small text and links on white use juhong text `#D0340F` (5.0:1).
- **Dark**: the lighter juhong `#FF5A2B` on night (5.9:1 on `#161516`). The ring turns off-white. Never put the light-mode
  juhong on a dark background; it goes dull.
- **Tinted and clear**: the colour drops out. The caret becomes white and the ring 65% white, so the caret is still the
  brightest part and the two pieces stay apart. In flat one-colour uses, both parts take the same colour (`mark-mono.svg`).
- Juhong is for the caret and for very little else: one link colour on the share page, one rule in the Open Graph image. It is
  never a background fill, and never a second accent inside the app: the interface keeps the system accent colour (which on the
  Mac is the user's own choice) and keeps red for destructive and overdue things.

## Clear space and minimum sizes

- **Clear space**: one caret width on every side (112 in the mark's units, 18% of its height). Nothing else comes inside it.
  The dashed line in the construction drawing is this box.
- **Mark**: 12 px tall at least (the caret is then 2 px wide). `favicon.svg` already carries its margin: use it as is at 16,
  32 and 48.
- **Wordmark**: 16 px tall at least. Below that, write bit in the system font.
- **App icon**: the system decides; the icon holds at 16 pt in the Finder and in Spotlight
  ([small sizes, enlarged](icon-renders/sheet-macOS-small-4x.png)).

![The flat mark at 16, 24, 32, 48 and 64 px tall, shown at 2×](images/small-sizes.png)

## Do and don't

Do:

- Keep the name lowercase, including at the start of a sentence where you can avoid starting with it.
- Use the light files on light backgrounds and the dark files on dark ones.
- Let the mark stand alone. It doesn't need a plate, a circle or a tagline.

Don't:

- Don't colour the ring, or the i and the t. One coloured thing.
- Don't swap the layers, pull the caret away from the ring (it becomes "lo"), or cut the caret's foot off.
- Don't put the mark on a juhong background, on photos, or on gradients.
- Don't add shadows, outlines, glows or a fake glass effect to the flat mark. Glass belongs to the system and to the icon.
- Don't set the wordmark in a font, stretch it, or rebuild it from the mark at the icon's weight.
- Don't use SF Symbols or other people's glyphs next to the mark as if they were part of it.

## In the product

### App icon

[`Apps/Shared/AppIcon.icon`](../../Apps/Shared/AppIcon.icon) is one Icon Composer document for iOS and macOS
(`supported-platforms: squares: shared`). Open it in Icon Composer to adjust; `tools/build.py icon` rewrites it from the numbers.

| | Caret (front group) | Bit (back group) | Background |
| --- | --- | --- | --- |
| Layer | `caret.svg`, a 112 × 608 pill | `ring.svg`, the 400 ring | fill only, no layer |
| Default | juhong, glass, translucency 0.35 | ink, opaque | paper, a vertical gradient |
| Dark | juhong dark, translucency 0.2 | off-white | night, a vertical gradient |
| Clear and tinted | white, translucency 0.15 | 65% white | the system's |
| Material | specular on, neutral shadow 0.45 | specular on, neutral shadow 0.4 | |

- The mark sits 16 right and 8 up of the centre of the canvas, which is where it looks centred: the ring is the heavy half.
- Nothing is baked into the artwork: no gradients, shadows or highlights in the SVGs. The glass, the shadow the caret throws on
  the ring and the edge highlights are all the system's, set in the document.
- The glass caret is the one detail: the ring is visible through it, so you see a whole 1 and a whole 0.

Renders, made with `ictool` (design generation 27), are in [icon-renders/](icon-renders/): every rendition for iOS and macOS at
1024, 64 and 32 px, and 16 px for the Mac. Contact sheets: [iOS](icon-renders/sheet-iOS.png),
[macOS](icon-renders/sheet-macOS.png), small sizes [enlarged](icon-renders/sheet-iOS-small-4x.png) and
[at actual size](icon-renders/sheet-macOS-small-actual.png).

On the iPhone 17 Simulator home screen:

![bit on the Simulator home screen](images/simulator-home.png)

### Share pages (M7)

- **Favicon**: `favicon.svg` as `<link rel="icon" type="image/svg+xml">`. It has no plate and switches with
  `prefers-color-scheme`. For the PNG fallback and the Apple touch icon, export `icon-renders/iOS-Default-1024.png` down to
  180 px; don't draw a second icon.
- **Open Graph image** (1200 × 630): paper background, the page title in the system font in ink, the wordmark small in the
  lower left with its clear space. No screenshot, no juhong fill.
- **Footer**: the wordmark at 16 to 20 px tall, linking home, in the variant that matches the page's colour scheme.
- **Links** on the share page may use juhong text `#D0340F` on light and `#FF5A2B` on dark.

### About window (Mac)

The stock About panel (`orderFrontStandardAboutPanel`), which shows the app icon, the name bit and the version. No custom
window, no wordmark image in the credits.

### Everywhere else in the apps

Nothing. No logo in the sidebar, toolbar, launch screen or empty states. The interface is the system's; the brand is the icon
on the way in.

## The three directions

All three were built as Icon Composer documents with the same colours and rendered the same way, so they can be compared
fairly. Each has a flat SVG, a sheet of the six renditions, and a small-size sheet in [explorations/](explorations/).

**A. One, zero** (chosen). The caret and the ring that make a b.

![Direction A](explorations/a-one-zero.png)

**B. A bit set.** Four tiles, one switched on: a nibble with one bit set.

![Direction B](explorations/b-bit-set.png)

**C. Full stop.** Two lines of writing; the last ends in a bit.

![Direction C](explorations/c-full-stop.png)

Why A:

- It is the only one that says the name. B and C are pictures of a category (a grid of things, lines of text) that a hundred
  apps already use; at 16 px B is an app launcher and C is a list.
- It carries both meanings of the product in two shapes: the bit (1 and 0) and writing (the caret). Neither needs explaining to
  work; it is a b either way.
- It survives being flat and tiny, which the favicon and the Open Graph image will need. Two shapes, two colours, legible at
  12 px.
- It gives the glass something real to do. A translucent caret over an opaque ring is one clear layered detail, where B and C
  only have flat pieces sitting side by side.

The working sheets are in explorations/process/ (removed in the repo cleanup; in git history): the first b on blue, the version with the caret and
ring apart (it reads "lo"), six colourways, layer order and glass, caret colours, materials and centring, wordmark weights, and
the tuning of the clear and tinted renditions.

## Rebuilding

```sh
python3 research/brand/tools/build.py all       # or: icon, svg, explore, renders
```

Needs Xcode's Icon Composer (`ictool`), ImageMagick and `swiftc`. `project.yml` adds `AppIcon.icon` to both targets as one
resource file (`options.fileTypes.icon`) and sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` for `BitMac` and `BitiOS`.
