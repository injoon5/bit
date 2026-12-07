#!/usr/bin/env python3
"""Crops of real captures, written to shots/crops/. Only crops: nothing is redrawn.
Usage: python3 tools/crops.py   (needs Pillow)"""
from PIL import Image
import os
here = os.path.dirname(os.path.abspath(__file__)); shots = os.path.join(here, "..", "shots")
os.makedirs(os.path.join(shots, "crops"), exist_ok=True)
CROPS = {  # name: (source, left, top, right, bottom) in source pixels (2x)
    "find": ("mac-quickopen", 470, 130, 2020, 1140),  # Open Quickly with ㅎㄱ typed, the page's first line (몇일 underlined) above it
}
for name, (src, *box) in CROPS.items():
    for ap in ("light", "dark"):
        Image.open(os.path.join(shots, f"{src}-{ap}.png")).crop(box).save(os.path.join(shots, "crops", f"{name}-{ap}.png"))
        print("crops/%s-%s.png" % (name, ap), box)
