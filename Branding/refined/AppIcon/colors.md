# bit app icon, refined: colors

Unchanged from `Apps/Shared/AppIcon.icon/icon.json`. Only `ring.svg` and
`caret.svg` change (the glyph is 9/8 larger). Values are display-p3.

| Layer | Light | Dark | Tinted |
| --- | --- | --- | --- |
| Background, top | `1.00000,1.00000,1.00000` | `0.13500,0.13000,0.13200` | system |
| Background, bottom | `0.97200,0.96800,0.96000` | `0.06000,0.05700,0.05700` | system |
| Caret | `0.95000,0.27000,0.13000` | `1.00000,0.38000,0.22000` | `1.00000,1.00000,1.00000` |
| Ring | `0.10500,0.10500,0.12000` | `0.94000,0.94000,0.95000` | `0.65000,0.65000,0.65000` |

## Geometry (1024 canvas)

| | Today | Refined |
| --- | --- | --- |
| Caret | x 328–440, y 200–808, rx 56 | x 303–429, y 162–846, rx 63 |
| Ring | centre 528, 576; R 200; hole r 88 | centre 528, 585; R 225; hole r 99 |

Scaled 9/8 about (528, 504), the centre of the glyph's box, so its optical
position doesn't move. The caret keeps circular ends (not the continuous
capsule): they match the ring and the wordmark's tittle, which are true circles.
