#!/usr/bin/env python3
"""Builds bit's brand assets from one set of numbers.

    python3 research/brand/tools/build.py icon      # Apps/Shared/AppIcon.icon
    python3 research/brand/tools/build.py svg       # mark, wordmark, favicon SVGs in research/brand/
    python3 research/brand/tools/build.py explore   # the three directions in research/brand/explorations/
    python3 research/brand/tools/build.py renders   # ictool renders in research/brand/icon-renders/
    python3 research/brand/tools/build.py all

Needs Xcode's Icon Composer (ictool), ImageMagick (montage) and swiftc (for svg2png.swift).
"""
import json, os, shutil, subprocess, sys, tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
BRAND = os.path.join(ROOT, "research", "brand")
ICON = os.path.join(ROOT, "Apps", "Shared", "AppIcon.icon")
ICTOOL = "/Applications/Xcode-27.3.0-Beta.2.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"

# ── Geometry, on an 8 px grid of the 1024 canvas ────────────────────────────────────────────────
STROKE = 112          # the caret's width and the ring's stroke
RING = 400            # the ring's outer diameter: the x-height
ASCENT = 576          # caret top to baseline
DESCENT = 32          # the caret runs past the baseline, as an insertion point does
MARK_W, MARK_H = RING, ASCENT + DESCENT          # 400 × 608
# Optical centre in the icon: 16 right and 8 up of the bounding-box centre (the caret is the lighter side).
ICON_X = (1024 - MARK_W) // 2 + 16               # 328
ICON_Y = (1024 - MARK_H) // 2 - 8                # 200

# ── Colour (Display P3 components; the sRGB values are in brand.md) ─────────────────────────────
JUHONG = (0.95, 0.27, 0.13)        # the primary, on light
JUHONG_DARK = (1.00, 0.38, 0.22)   # the primary, on dark
INK = (0.105, 0.105, 0.12)
INK_DARK = (0.94, 0.94, 0.95)      # the ring on dark
PAPER_TOP, PAPER_BOTTOM = (1, 1, 1), (0.972, 0.968, 0.96)
NIGHT_TOP, NIGHT_BOTTOM = (0.135, 0.13, 0.132), (0.06, 0.057, 0.057)
# Flat sRGB equivalents for SVG (P3 → sRGB, clipped to gamut).
HEX = {"juhong": "#F53B12", "juhong_dark": "#FF5A2B", "ink": "#1B1B1F", "ink_dark": "#F0F0F2",
       "paper": "#FFFFFF", "night": "#161516"}


def p3(c, a=1.0):
    return "display-p3:%.5f,%.5f,%.5f,%.5f" % (c[0], c[1], c[2], a)


def vertical(top, bottom):
    return {"linear-gradient": [p3(top), p3(bottom)],
            "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}}


def solid_by_appearance(light, dark, mono):
    return [{"value": {"solid": p3(light)}},
            {"appearance": "dark", "value": {"solid": p3(dark)}},
            {"appearance": "tinted", "value": {"solid": p3(mono)}}]


def svg(body, w=1024, h=1024, extra=""):
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="%g" height="%g" viewBox="0 0 %g %g"%s>%s</svg>\n'
            % (w, h, w, h, extra, body))


def caret(x, y, fill=None):
    f = ' fill="%s"' % fill if fill else ""
    return '<rect x="%g" y="%g" width="%g" height="%g" rx="%g"%s/>' % (x, y, STROKE, MARK_H, STROKE / 2, f)


def ring(x, y):
    """The ring as a filled outline (two circles, even-odd), so the layer has no strokes to expand."""
    cx, cy, R, r = x + RING / 2, y + ASCENT - RING / 2, RING / 2, RING / 2 - STROKE
    def circle(rad):
        return "M%g %gA%g %g 0 1 0 %g %gA%g %g 0 1 0 %g %gZ" % (cx - rad, cy, rad, rad, cx + rad, cy, rad, rad, cx - rad, cy)
    return '<path fill-rule="evenodd" d="%s%s"/>' % (circle(R), circle(r))


# ── The Icon Composer document ──────────────────────────────────────────────────────────────────
def icon_document():
    return {
        "fill-specializations": [
            {"value": vertical(PAPER_TOP, PAPER_BOTTOM)},
            {"appearance": "dark", "value": vertical(NIGHT_TOP, NIGHT_BOTTOM)},
        ],
        "groups": [
            {   # Front: the caret, a bar of vermilion glass. The ring shows through it.
                "name": "Caret",
                "layers": [{
                    "name": "Caret", "image-name": "caret.svg", "glass": True,
                    "fill-specializations": solid_by_appearance(JUHONG, JUHONG_DARK, (1, 1, 1)),
                    "position": {"scale": 1, "translation-in-points": [0, 0]},
                }],
                "lighting": "individual",
                "specular": True,
                "shadow": {"kind": "neutral", "opacity": 0.45},
                "translucency-specializations": [
                    {"value": {"enabled": True, "value": 0.35}},
                    {"appearance": "dark", "value": {"enabled": True, "value": 0.2}},
                    # Clear and tinted: nearly opaque, so the caret stays the brightest thing.
                    {"appearance": "tinted", "value": {"enabled": True, "value": 0.15}},
                ],
            },
            {   # Back: the bit, an opaque ink ring.
                "name": "Bit",
                "layers": [{
                    "name": "Ring", "image-name": "ring.svg", "glass": True,
                    "fill-specializations": solid_by_appearance(INK, INK_DARK, (0.65, 0.65, 0.65)),
                    "position": {"scale": 1, "translation-in-points": [0, 0]},
                }],
                "lighting": "individual",
                "specular": True,
                "shadow": {"kind": "neutral", "opacity": 0.4},
                "translucency": {"enabled": False, "value": 0.5},
            },
        ],
        "supported-platforms": {"squares": "shared"},
    }


def write_icon(path, doc, assets):
    if os.path.exists(path):
        shutil.rmtree(path)
    os.makedirs(os.path.join(path, "Assets"))
    for name, body in assets.items():
        with open(os.path.join(path, "Assets", name), "w") as f:
            f.write(svg(body))
    with open(os.path.join(path, "icon.json"), "w") as f:
        json.dump(doc, f, indent=2)
        f.write("\n")


def build_icon():
    write_icon(ICON, icon_document(), {"caret.svg": caret(ICON_X, ICON_Y), "ring.svg": ring(ICON_X, ICON_Y)})
    print("wrote", os.path.relpath(ICON, ROOT))


# ── ictool ──────────────────────────────────────────────────────────────────────────────────────
RENDITIONS = ["Default", "Dark", "ClearLight", "ClearDark", "TintedLight", "TintedDark"]


def ictool(doc, out, platform, rendition, px, scale=1):
    cmd = [ICTOOL, doc, "--export-image", "--output-file", out, "--platform", platform, "--rendition", rendition,
           "--width", str(px // scale), "--height", str(px // scale), "--scale", str(scale), "--design-generation", "27"]
    if rendition.startswith("Tinted"):
        cmd += ["--tint-color", "0.6", "--tint-strength", "0.75"]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(out):
        sys.exit("ictool failed for %s %s %d: %s%s" % (platform, rendition, px, r.stdout, r.stderr))


def montage(files, out, cols, pad=16, background="#8a8a8e", label=False):
    cmd = ["magick", "montage"]
    if label:
        cmd += ["-font", "/System/Library/Fonts/SFNS.ttf", "-pointsize", "22", "-fill", "#ffffff", "-label", "%t"]
    cmd += files + ["-tile", "%dx" % cols, "-geometry", "+%d+%d" % (pad, pad), "-background", background,
                    "-depth", "8", "-define", "png:compression-level=9", out]
    subprocess.run(cmd, check=True)


def build_renders():
    out = os.path.join(BRAND, "icon-renders")
    if os.path.exists(out):
        shutil.rmtree(out)
    os.makedirs(out)
    sheets = {}
    for platform in ("iOS", "macOS"):
        sizes = [1024, 64, 32] + ([16] if platform == "macOS" else [])
        for px in sizes:
            for rendition in RENDITIONS:
                f = os.path.join(out, "%s-%s-%d.png" % (platform, rendition, px))
                ictool(ICON, f, platform, rendition, px)
                # ictool writes 16-bit PNGs; 8 bits (profile kept) is plenty for a reference render.
                subprocess.run(["magick", f, "-depth", "8", "-define", "png:compression-level=9", f], check=True)
                sheets.setdefault((platform, px), []).append(f)
    tmp = tempfile.mkdtemp()
    for platform in ("iOS", "macOS"):
        # The six renditions at 512, then each small size enlarged 4× with hard pixels, to judge them honestly.
        big = []
        for f in sheets[(platform, 1024)]:
            g = os.path.join(tmp, os.path.basename(f))
            subprocess.run(["magick", f, "-resize", "512x512", g], check=True)
            big.append(g)
        montage(big, os.path.join(out, "sheet-%s.png" % platform), 6, label=True)
        small = []
        for px in [k[1] for k in sheets if k[0] == platform and k[1] != 1024]:
            for f in sheets[(platform, px)]:
                g = os.path.join(tmp, "x" + os.path.basename(f))
                subprocess.run(["magick", f, "-filter", "point", "-resize", "%dx%d" % (px * 4, px * 4), g], check=True)
                small.append(g)
        montage(small, os.path.join(out, "sheet-%s-small-4x.png" % platform), 6, pad=10)
        actual = [f for k in sorted(sheets, key=lambda k: -k[1]) if k[0] == platform and k[1] != 1024 for f in sheets[k]]
        montage(actual, os.path.join(out, "sheet-%s-small-actual.png" % platform), 6, pad=8)
    shutil.rmtree(tmp)
    print("wrote", os.path.relpath(out, ROOT))


# ── Flat SVGs: the mark, the wordmark, the favicon ──────────────────────────────────────────────
def flat_caret(x, y, s, fill, cls=None):
    paint = 'class="%s"' % cls if cls else 'fill="%s"' % fill
    return '<rect x="%g" y="%g" width="%g" height="%g" rx="%g" %s/>' % (x, y, s, MARK_H, s / 2, paint)


def flat_ring(x, y, s, fill, cls=None):
    """The ring as an outline, cut off under the caret so nothing of it shows at the caret's left edge."""
    import math
    cx, cy, R, r = x + RING / 2, y + ASCENT - RING / 2, RING / 2, RING / 2 - s
    xi = x + s / 2
    dy = math.sqrt(R * R - (xi - cx) ** 2)
    paint = 'class="%s"' % cls if cls else 'fill="%s"' % fill
    return ('<path fill-rule="evenodd" d="M%g %.3fA%g %g 0 1 1 %g %.3fZM%g %gA%g %g 0 1 0 %g %gA%g %g 0 1 0 %g %gZ" %s/>'
            % (xi, cy - dy, R, R, xi, cy + dy, cx - r, cy, r, r, cx + r, cy, r, r, cx - r, cy, paint))


def mark_body(x, y, caret_fill, ring_fill, s=STROKE):
    return flat_ring(x, y, s, ring_fill) + flat_caret(x, y, s, caret_fill)


# The wordmark is the regular cut of the same drawing: stroke 84 on the same 400 x-height.
# Baseline at y = ASCENT, x-height line at y = ASCENT - RING.
WORD_STROKE = 84
WORD_BI = 84                   # bowl to the i's stem
WORD_IT = 104                  # the i's stem to the t's stem
WORD_W = 872


def wordmark_body(caret_fill, ink):
    xh, s = ASCENT - RING, WORD_STROKE
    parts = [mark_body(0, 0, caret_fill, ink, s)]
    # i: a stem of x-height and a tittle a little wider than the stem, its top just under the caret's.
    ix = RING + WORD_BI
    parts.append('<rect x="%g" y="%g" width="%g" height="%g" rx="%g" fill="%s"/>' % (ix, xh, s, RING, s / 2, ink))
    parts.append('<circle cx="%g" cy="56" r="48" fill="%s"/>' % (ix + s / 2, ink))
    # t: a shorter stem that turns into a foot, and a slightly lighter bar hung from the x-height line.
    cx = ix + s + WORD_IT + s / 2
    foot = ASCENT - s / 2
    parts.append('<path d="M%g 114V%gA96 96 0 0 0 %g %gH%g" fill="none" stroke="%s" stroke-width="%g" stroke-linecap="round"/>'
                 % (cx, foot - 96, cx + 96, foot, cx + 116, ink, s))
    parts.append('<path d="M%g %gH%g" fill="none" stroke="%s" stroke-width="72" stroke-linecap="round"/>'
                 % (cx - 50, xh + 36, cx + 82, ink))
    return "".join(parts)


def squircle(size, fill, x=0, y=0):
    # A continuous-corner stand-in for flat previews: a superellipse close to the system icon shape.
    import math
    n, r = 5.0, size / 2
    pts = []
    for i in range(0, 360, 2):
        t = math.radians(i)
        c, s_ = math.cos(t), math.sin(t)
        px = r + r * (abs(c) ** (2 / n)) * (1 if c >= 0 else -1)
        py = r + r * (abs(s_) ** (2 / n)) * (1 if s_ >= 0 else -1)
        pts.append("%.2f %.2f" % (x + px, y + py))
    return '<path d="M%sZ" fill="%s"/>' % ("L".join(pts), fill)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def build_svg():
    h = HEX
    title = '<title>bit</title>'
    write(os.path.join(BRAND, "mark.svg"), svg(title + mark_body(0, 0, h["juhong"], h["ink"]), MARK_W, MARK_H))
    write(os.path.join(BRAND, "mark-dark.svg"), svg(title + mark_body(0, 0, h["juhong_dark"], h["ink_dark"]), MARK_W, MARK_H))
    write(os.path.join(BRAND, "mark-mono.svg"), svg(title + mark_body(0, 0, "currentColor", "currentColor"), MARK_W, MARK_H))
    write(os.path.join(BRAND, "wordmark.svg"), svg(title + wordmark_body(h["juhong"], h["ink"]), WORD_W, MARK_H))
    write(os.path.join(BRAND, "wordmark-dark.svg"), svg(title + wordmark_body(h["juhong_dark"], h["ink_dark"]), WORD_W, MARK_H))
    # Favicon: the mark alone, no plate; it follows the page's colour scheme.
    style = ('<style>.c{fill:%s}.r{fill:%s}@media(prefers-color-scheme:dark){.c{fill:%s}.r{fill:%s}}</style>'
             % (h["juhong"], h["ink"], h["juhong_dark"], h["ink_dark"]))
    fav = (title + style + '<g transform="translate(202 42) scale(1.25)">'
           + flat_ring(0, 0, STROKE, None, "r") + flat_caret(0, 0, STROKE, None, "c") + "</g>")
    write(os.path.join(BRAND, "favicon.svg"), svg(fav, 864, 864))
    print("wrote the mark, wordmark and favicon SVGs")


def svg2png(src, dst, width):
    tool = os.path.join(tempfile.gettempdir(), "bit-svg2png")
    if not os.path.exists(tool):
        subprocess.run(["swiftc", "-O", os.path.join(os.path.dirname(__file__), "svg2png.swift"), "-o", tool], check=True)
    subprocess.run([tool, src, dst, str(width)], check=True)


def plate(inner_svg_path, out_png, width, height, background, scale):
    """Places an SVG, centred, on a flat plate (for the guide's images)."""
    tmp = tempfile.mkdtemp()
    fg = os.path.join(tmp, "fg.png")
    svg2png(inner_svg_path, fg, scale)
    subprocess.run(["magick", "-size", "%dx%d" % (width, height), "xc:" + background, fg, "-gravity", "center",
                    "-composite", out_png], check=True)
    shutil.rmtree(tmp)


def build_guide_images():
    img = os.path.join(BRAND, "images")
    os.makedirs(img, exist_ok=True)
    h = HEX
    tmp = tempfile.mkdtemp()
    # Wordmark on paper and on night.
    plate(os.path.join(BRAND, "wordmark.svg"), os.path.join(tmp, "wl.png"), 1200, 600, h["paper"], 520)
    plate(os.path.join(BRAND, "wordmark-dark.svg"), os.path.join(tmp, "wd.png"), 1200, 600, h["night"], 520)
    subprocess.run(["magick", os.path.join(tmp, "wl.png"), os.path.join(tmp, "wd.png"), "+append",
                    os.path.join(img, "wordmark.png")], check=True)
    plate(os.path.join(BRAND, "mark.svg"), os.path.join(tmp, "ml.png"), 600, 600, h["paper"], 220)
    plate(os.path.join(BRAND, "mark-dark.svg"), os.path.join(tmp, "md.png"), 600, 600, h["night"], 220)
    subprocess.run(["magick", os.path.join(tmp, "ml.png"), os.path.join(tmp, "md.png"), "+append",
                    os.path.join(img, "mark.png")], check=True)
    # Construction: the grid, the keylines and the clear space.
    write(os.path.join(tmp, "c.svg"), construction_svg())
    svg2png(os.path.join(tmp, "c.svg"), os.path.join(img, "construction.png"), 1600)
    # The flat mark at favicon sizes, actual pixels and enlarged.
    rows = []
    for name, bg in (("mark.svg", h["paper"]), ("mark-dark.svg", h["night"])):
        cells = []
        for px in (16, 24, 32, 48, 64):
            f = os.path.join(tmp, "s%d%s.png" % (px, name))
            plate(os.path.join(BRAND, name), f, 96, 96, bg, round(px * MARK_W / MARK_H))
            cells.append(f)
        row = os.path.join(tmp, "row" + name + ".png")
        subprocess.run(["magick"] + cells + ["+append", row], check=True)
        rows.append(row)
    subprocess.run(["magick"] + rows + ["-append", "-filter", "point", "-resize", "200%", os.path.join(img, "small-sizes.png")],
                   check=True)
    shutil.rmtree(tmp)
    print("wrote the guide images")


def construction_svg():
    # The mark at 1:1 in a frame, with its measurements in units of the stroke.
    ox, oy = 500, 196
    g = []
    g.append('<rect width="1600" height="1000" fill="#fff"/>')
    grid = "".join('<path d="M%d %dV%d" stroke="#000" stroke-opacity=".06"/>' % (ox + i * 56, oy - 112, oy + MARK_H + 112)
                   for i in range(-2, 10))
    grid += "".join('<path d="M%d %dH%d" stroke="#000" stroke-opacity=".06"/>' % (ox - 112, oy + i * 56, ox + MARK_W + 112)
                    for i in range(-2, 14) if oy + i * 56 <= oy + MARK_H + 112)
    g.append(grid)
    # Clear space: one stroke on every side.
    g.append('<rect x="%d" y="%d" width="%d" height="%d" fill="none" stroke="%s" stroke-dasharray="6 6" stroke-width="2"/>'
             % (ox - STROKE, oy - STROKE, MARK_W + 2 * STROKE, MARK_H + 2 * STROKE, HEX["juhong"]))
    g.append(mark_body(ox, oy, HEX["juhong"], HEX["ink"]))
    # Keylines.
    def hline(y, label):
        return ('<path d="M%d %dH%d" stroke="#0A84FF" stroke-width="1.5"/><text x="%d" y="%d" font-family="SF Pro Text, -apple-system, Helvetica" font-size="22" fill="#0A6CFF">%s</text>'
                % (ox - 150, y, ox + MARK_W + 170, ox + MARK_W + 186, y + 7, label))
    g.append(hline(oy, "caret top, 0"))
    g.append(hline(oy + ASCENT - RING, "x-height, 176"))
    g.append(hline(oy + ASCENT, "baseline, 576"))
    g.append(hline(oy + MARK_H, "caret foot, 608"))
    t = '<text x="%d" y="%d" font-family="SF Pro Text, -apple-system, Helvetica" font-size="22" fill="#6e6e73" text-anchor="%s">%s</text>'
    g.append(t % (ox - 170, oy + 300, "end", "caret 112 × 608"))
    g.append(t % (ox - 170, oy + 332, "end", "ends fully round"))
    g.append(t % (ox + 200, oy + MARK_H + 170, "middle", "ring 400 across, stroke 112, counter 176"))
    g.append(t % (ox + 200, oy - 132, "middle", "clear space: one stroke (112) on every side"))
    return svg("".join(g), 1600, 1000)


# ── Explorations ────────────────────────────────────────────────────────────────────────────────
def direction_b():
    # "A bit set": four tiles, one on.
    t, gap = 208, 48
    x0 = (1024 - 2 * t - gap) / 2
    cells = [(x0, x0), (x0 + t + gap, x0), (x0, x0 + t + gap), (x0 + t + gap, x0 + t + gap)]
    r = '<rect x="%g" y="%g" width="%g" height="%g" rx="56"/>'
    off = "".join(r % (x, y, t, t) for i, (x, y) in enumerate(cells) if i != 1)
    on = r % (cells[1][0], cells[1][1], t, t)
    return {"on.svg": on, "off.svg": off}


def direction_c():
    # "Full stop": two lines of writing; the last one ends in a bit.
    h = 112
    line1 = '<rect x="232" y="344" width="560" height="%d" rx="%d"/>' % (h, h // 2)
    line2 = '<rect x="232" y="568" width="296" height="%d" rx="%d"/>' % (h, h // 2)
    dot = '<circle cx="664" cy="624" r="72"/>'
    return {"on.svg": dot, "off.svg": line1 + line2}


def two_group_doc(front, back, front_translucency=None):
    doc = icon_document()
    doc["groups"][0]["layers"][0]["image-name"] = front
    doc["groups"][1]["layers"][0]["image-name"] = back
    if front_translucency is not None:
        doc["groups"][0].pop("translucency-specializations")
        doc["groups"][0]["translucency"] = {"enabled": False, "value": 0.5}
    return doc


def flat_preview(assets, front, back):
    """The same direction, flat: light and dark plates side by side."""
    h = HEX
    def tint(body, color):
        return '<g fill="%s">%s</g>' % (color, body)
    def one(dx, bg, c_front, c_back):
        return ('<g transform="translate(%d 0)">' % dx + squircle(1024, bg)
                + tint(assets[back], c_back) + tint(assets[front], c_front) + "</g>")
    body = ('<rect width="2176" height="1152" fill="#8a8a8e"/><g transform="translate(48 64)">'
            + one(0, "#FCFBFA", h["juhong"], h["ink"]) + one(1056, h["night"], h["juhong_dark"], h["ink_dark"]) + "</g>")
    return svg(body, 2176, 1152)


def build_explorations():
    out = os.path.join(BRAND, "explorations")
    os.makedirs(out, exist_ok=True)      # explorations/process/ holds the working sheets; leave it alone
    tmp = tempfile.mkdtemp()
    a = {"caret.svg": caret(ICON_X, ICON_Y), "ring.svg": ring(ICON_X, ICON_Y)}
    directions = [
        ("a-one-zero", a, "caret.svg", "ring.svg", icon_document()),
        ("b-bit-set", direction_b(), "on.svg", "off.svg", None),
        ("c-full-stop", direction_c(), "on.svg", "off.svg", None),
    ]
    for name, assets, front, back, doc in directions:
        doc = doc or two_group_doc(front, back, front_translucency=False)
        d = os.path.join(tmp, name + ".icon")
        write_icon(d, doc, assets)
        flat = os.path.join(out, name + "-flat.svg")
        write(flat, flat_preview(assets, front, back))
        files = []
        for rendition in RENDITIONS:
            f = os.path.join(tmp, "%s-%s.png" % (name, rendition))
            ictool(d, f, "iOS", rendition, 512)
            files.append(f)
        for px in (64, 32):
            for rendition in ("Default", "Dark"):
                f = os.path.join(tmp, "%s-%s-%d.png" % (name, rendition, px))
                ictool(d, f, "iOS", rendition, px)
        montage(files, os.path.join(out, name + ".png"), 6)
        small = [os.path.join(tmp, "%s-%s-%d.png" % (name, r, px)) for px in (64, 32) for r in ("Default", "Dark")]
        montage(small, os.path.join(out, name + "-small.png"), 4, pad=12)
    shutil.rmtree(tmp)
    print("wrote", os.path.relpath(out, ROOT))


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else "all"
    steps = {"icon": [build_icon], "svg": [build_svg, build_guide_images], "explore": [build_explorations],
             "renders": [build_renders]}
    for step in (steps[what] if what in steps else [build_icon, build_svg, build_guide_images, build_explorations, build_renders]):
        step()
