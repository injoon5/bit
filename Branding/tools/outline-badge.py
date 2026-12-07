#!/usr/bin/env python3
"""Writes svg/badge-shared-with-bit*.svg with the label outlined (no font needed
where the badge is served). Needs: pip install fonttools brotli.
Usage: python3 tools/outline-badge.py   (from Branding/)"""
import io, re, pathlib
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

root = pathlib.Path(__file__).resolve().parent.parent
font = instancer.instantiateVariableFont(TTFont(root / "fonts/PretendardVariable.woff2"), {"wght": 500})
cmap, glyphs, upm = font.getBestCmap(), font.getGlyphSet(), font["head"].unitsPerEm

def outline(text, size, x, baseline, tracking=0.0):
    """Path data for `text` set at `size` px from x on `baseline`; returns (d, width)."""
    s, d, pen_x = size / upm, [], x
    for ch in text:
        g = glyphs[cmap[ord(ch)]]
        pen = SVGPathPen(glyphs, ntos=lambda v: f"{v:.2f}".rstrip("0").rstrip("."))
        g.draw(TransformPen(pen, (s, 0, 0, -s, pen_x, baseline)))
        d.append(pen.getCommands())
        pen_x += g.width * s + tracking * size
    return "".join(d), pen_x - x - tracking * size

wordmark = re.search(r"<title>bit</title>(.*)</svg>", (root / "svg/wordmark.svg").read_text(), re.S).group(1)
Ht, SIZE = 36, 13                                     # pill height, label size
LIFT, DROP, DX, GAP_C = 1, .25, .75, 6.5              # chosen by eye; see process/explorations/badge-centered
CAP = font["OS/2"].sCapHeight / upm * SIZE             # label cap height in px

def badge(mode, plate, edge, text, ink, caret, lift=None, drop=None, dx=None, gap=None):
    """mode "baseline": the wordmark (14 tall) stands on the label's baseline.
    mode "centered": the wordmark (16 tall) is centred in the pill by its full height,
    and the label's caps are centred on the same line."""
    WM = 14 if mode == "baseline" else 16
    # Optical corrections for "centered" (px): the wordmark is bottom-heavy (the ring), so it
    # goes up; the label comes down a hair to meet it; the group moves right because the
    # t's foot is a lighter edge than the S.
    c = mode == "centered"
    lift = (LIFT if c else 0) if lift is None else lift
    drop = (DROP if c else 0) if drop is None else drop
    dx = (DX if c else 0) if dx is None else dx
    GAP = (GAP_C if c else 6) if gap is None else gap
    wm_w = 872 / 608 * WM
    _, tw = outline("Shared with", SIZE, 0, 0, .005)
    W = round((tw + GAP + wm_w + 2 * 31) / 2) * 2      # 31 px of plate either side
    x0 = (W - (tw + GAP + wm_w)) / 2 + dx
    base = Ht / 2 + CAP / 2 + drop                      # label caps centred in the pill
    label, _ = outline("Shared with", SIZE, x0, base, .005)
    wm_y = base - WM * 576 / 608 if mode == "baseline" else (Ht - WM) / 2 - lift
    wm = wordmark.replace("#1B1B1F", ink).replace("#F53B12", caret)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{Ht}" viewBox="0 0 {W} {Ht}"><title>Shared with bit</title>'
            f'<rect x=".5" y=".5" width="{W-1}" height="{Ht-1}" rx="17.5" fill="{plate}" stroke="{edge}"/>'
            f'<path d="{label}" fill="{text}"/>'
            f'<g transform="translate({x0+tw+GAP:.2f} {wm_y:.2f}) scale({WM/608:.5f})">{wm}</g></svg>\n')

LIGHT = ("#FFFFFF", "#E4E1DC", "#6B6B72", "#1B1B1F", "#F53B12")
DARK = ("#1C1B1C", "#343336", "#9A9AA0", "#F0F0F2", "#FF5A2B")
out = {
    # The default (chosen 2026-12-07): centred, adjusted by eye.
    "svg/badge-shared-with-bit.svg": badge("centered", *LIGHT),
    "svg/badge-shared-with-bit-dark.svg": badge("centered", *DARK),
    # The shared-baseline alternative, kept for reference.
    "process/explorations/badge-baseline/badge-shared-with-bit.svg": badge("baseline", *LIGHT),
    "process/explorations/badge-baseline/badge-shared-with-bit-dark.svg": badge("baseline", *DARK),
}
for name, s in out.items():
    (root / name).parent.mkdir(parents=True, exist_ok=True)
    (root / name).write_text(s); print(name)

# Explorations: python3 tools/outline-badge.py explore
import sys
if "explore" in sys.argv:
    d = root / "process/explorations/badge-centered"; d.mkdir(parents=True, exist_ok=True)
    for name, kw in {"0-geometric": dict(lift=0, drop=0, dx=0, gap=6), "1-lift-0.5": dict(lift=.5, drop=0, dx=.5, gap=6),
                     "2-lift-1": dict(lift=1, drop=0, dx=.5, gap=6.5), "3-lift-1-drop-0.25": dict(lift=1, drop=.25, dx=.75, gap=6.5),
                     "4-lift-1.5": dict(lift=1.5, drop=.25, dx=.75, gap=7)}.items():
        (d / f"{name}.svg").write_text(badge("centered", *LIGHT, **kw))
