#!/usr/bin/env python3 -I
"""scripts/test-accent.sh's comparison: the same windows pictured with a green and with an orange system accent.
Where they differ in a saturated green or orange, the system accent shows in Glimmer: that fails. Glimmer's own purple
must show somewhere.     accent-diff.py <green run folder> <orange run folder>"""
import colorsys, os, subprocess, sys

def pixels(path):
    ppm = subprocess.run(["magick", path, "-depth", "8", "ppm:-"], capture_output=True).stdout
    parts = ppm.split(maxsplit=4)
    return int(parts[1]), int(parts[2]), parts[4]

def hue(r, g, b):
    h, l, s = colorsys.rgb_to_hls(r / 255, g / 255, b / 255)
    return h * 360, l, s

# System chrome that keeps the system's accent, as focus rings, the caret and text selection do (the coordinator,
# 2026-12-02): the selected tab in the Settings window's toolbar, drawn by AppKit. With Multicolor (the default) it takes
# Glimmer's AccentColor and is purple; only someone who chose an accent of their own sees theirs there. Per picture:
# the rows from the top that are left out. A focused text field is allowed too, its focus ring, selected text and caret:
# what differs then lies within one box the size of a field (at most 260 × 48 px; Image Size's Width field with its
# text selected gave about 100 × 30, Settings' caret 2 × 16).
ALLOWED_TOP_ROWS = {"settings-2.png": 90}

green_dir, orange_dir = sys.argv[1], sys.argv[2]
bad = 0; purple = 0
for name in sorted(f for f in os.listdir(green_dir) if f.endswith(".png") and f != "contact-sheet.png"):
    other = os.path.join(orange_dir, name)
    if not os.path.exists(other):
        print(f"– {name}: no orange picture to compare with"); continue
    w1, h1, a = pixels(os.path.join(green_dir, name)); w2, h2, b = pixels(other)
    if (w1, h1) != (w2, h2):
        print(f"– {name}: sizes differ ({w1}×{h1}, {w2}×{h2}); not compared"); continue
    leak = violet = 0; spots = []
    skip = ALLOWED_TOP_ROWS.get(name, 0) * w1 * 3   # the window's own rows: pictures are of one window each
    for i in range(skip, w1 * h1 * 3, 3):
        p, q = a[i:i + 3], b[i:i + 3]
        hp, lp, sp = hue(*p)
        if 265 <= hp <= 300 and sp > 0.45 and 0.25 < lp < 0.8: violet += 1
        if p == q or max(abs(p[k] - q[k]) for k in range(3)) < 40: continue
        hq, lq, sq = hue(*q)
        if (95 <= hp <= 150 and sp > 0.35) or (15 <= hq <= 45 and sq > 0.35):
            leak += 1; spots.append(((i // 3) % w1, (i // 3) // w1))
    purple += violet
    if spots:
        xs = [s[0] for s in spots]; ys = [s[1] for s in spots]
        bw, bh = max(xs) - min(xs) + 1, max(ys) - min(ys) + 1
        if bw <= 260 and bh <= 48:
            print(f"✔ {name}: only a focused field follows the system accent ({leak} px in {bw} × {bh} at {min(xs)},{min(ys)}: its ring, selection or caret)"); continue
    if leak > 30: bad += 1; print(f"✘ {name}: {leak} pixels follow the system accent")
    else: print(f"✔ {name}: the system accent doesn't show ({leak} px differ), {violet} px of Glimmer's purple")
if purple == 0: bad += 1; print("✘ no purple anywhere: the app's accent isn't drawn")
print("Glimmer's accent holds whatever the system accent." if not bad else f"{bad} picture(s) show the system accent.")
sys.exit(1 if bad else 0)
