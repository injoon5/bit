# bit Debug icon: colors

Blueprint: the complement of vermilion. Same Icon Composer layer setup as
`Apps/Shared/AppIcon.icon` (Caret group in front with glass, Ring group behind);
only the two layer SVGs and these fills differ. Values are display-p3.

## Background (linear gradient, top to bottom)

| Appearance | Top | Bottom |
| --- | --- | --- |
| Light | `display-p3:0.20000,0.42000,0.98000,1.00000` | `display-p3:0.09000,0.25000,0.82000,1.00000` |
| Dark | `display-p3:0.06000,0.10000,0.26000,1.00000` | `display-p3:0.02500,0.04500,0.14000,1.00000` |

## Caret (`caret.svg`)

| Appearance | Fill |
| --- | --- |
| Light | `display-p3:0.62000,0.90000,1.00000,1.00000` |
| Dark | `display-p3:0.62000,0.90000,1.00000,1.00000` |
| Tinted | `display-p3:0.65000,0.65000,0.65000,1.00000` |

## Ring (`ring.svg`)

| Appearance | Fill |
| --- | --- |
| Light | `display-p3:1.00000,1.00000,1.00000,1.00000` |
| Dark | `display-p3:0.38000,0.58000,1.00000,1.00000` |
| Tinted | `display-p3:1.00000,1.00000,1.00000,1.00000` |

Tinted swaps the real icon's greys (there the caret is 1.0 and the ring 0.65),
so the two also differ in tinted mode beyond the mirrored letter.

Keep the real icon's other settings: translucency on the caret (0.35 light,
0.2 dark, 0.15 tinted), neutral shadows (0.45 caret, 0.4 ring), specular on.

## Geometry (1024 canvas)

The d is the b mirrored about x = 512.

| Files | Ring | Caret |
| --- | --- | --- |
| `ring.svg`, `caret.svg` (follow `refined/AppIcon`) | centre 496, 585; R 225; hole r 99 | x 595–721, y 162–846, rx 63 |
| `canon-size/` (if the b stays as it is today) | centre 496, 576; R 200; hole r 88 | x 584–696, y 200–808, rx 56 |

## sRGB stand-ins (web: `svg/favicon-debug.svg`, `svg/icon-tile-debug*.svg`)

Cobalt `#1F63F2`, deep cobalt `#0F3FD1`, caret `#9EE5FF`, navy `#0F1A42` to
`#060B24`, dark ring `#6194FF`.
