#!/usr/bin/env python3
"""Review sheets: each full-page render scaled down and cut into side-by-side columns.
Usage: python3 tools/overview.py <outdir> [name-filter ...]"""
import sys, os, glob
from PIL import Image
here = os.path.dirname(os.path.abspath(__file__)); out = sys.argv[1]; os.makedirs(out, exist_ok=True)
for f in sorted(glob.glob(os.path.join(here, "..", "renders", "*.png"))):
    n = os.path.basename(f)[:-4]
    if sys.argv[2:] and not any(n.startswith(x) for x in sys.argv[2:]): continue
    im = Image.open(f).convert("RGB"); W = 640 if "-1440-" in n else 390
    s = im.resize((W, round(im.height * W / im.width)), Image.LANCZOS); H = 1560; cols = -(-s.height // H)
    for part in range(0, cols, 3):
        k = min(3, cols - part); sheet = Image.new("RGB", (k * (W + 12) - 12, min(H, s.height)), (128, 128, 128))
        for i in range(k): sheet.paste(s.crop((0, (part + i) * H, W, min(s.height, (part + i + 1) * H))), (i * (W + 12), 0))
        sheet.save(os.path.join(out, f"{n}{'' if cols <= 3 else '-' + str(part // 3)}.png"))
